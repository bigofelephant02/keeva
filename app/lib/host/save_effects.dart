part of 'effect_host.dart';

extension DraftSaveHost on EffectHost {
  Future<DraftSaveEventView?> runDraftSave(Future<DraftSaveReplyView> request) {
    final job = _driveDraftSave(request);
    final finished = job.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _accepted.add(finished);
    _draftSaves.add(finished);
    return job.whenComplete(() {
      _accepted.remove(finished);
      _draftSaves.remove(finished);
    });
  }

  Future<void> drainDraftSaves() async {
    await Future.wait(_draftSaves.toList(growable: false));
  }

  Future<DraftSaveEventView?> _driveDraftSave(
    Future<DraftSaveReplyView> request,
  ) async {
    final reply = await request;
    DraftSaveEventView? result;
    for (final event in reply.events) {
      if (event.kind == DraftSaveEventKindView.recentSaveFailed) {
        if (!_disposed) {
          _events.add(const EventView(kind: EventKind.recentSaveFailed));
        }
      } else {
        result = event;
      }
    }
    for (final effect in reply.effects) {
      final outcome = await _executeDraftSave(effect);
      if (outcome != null) {
        result =
            await _driveDraftSave(reportDraftSaveEffect(outcome: outcome)) ??
            result;
      }
    }
    for (final event in reply.events) {
      if (event.access case final access?) await _drive(access);
    }
    if (reply.events.any(
      (event) => switch (event.kind) {
        DraftSaveEventKindView.saved ||
        DraftSaveEventKindView.structureSaved ||
        DraftSaveEventKindView.historyDeleted ||
        DraftSaveEventKindView.librarySettingsSaved ||
        DraftSaveEventKindView.credentialsSaved ||
        DraftSaveEventKindView.recoveryHeld => true,
        DraftSaveEventKindView.failed =>
          event.issue == DraftSaveIssueView.externalModification,
        _ => false,
      },
    )) {
      await notifyChanged();
    }
    return result;
  }

  Future<DraftSaveOutcomeView?> _executeDraftSave(
    DraftSaveEffectView effect,
  ) async {
    final kind = effect.kind;
    if (kind == DraftSaveEffectKindView.endAccess) {
      await _platform.endAccess(effect.reference);
      return null;
    }
    if (kind == DraftSaveEffectKindView.releaseReference) {
      await _platform.releaseReference(effect.reference);
      return null;
    }
    if (kind == null) return null;

    DraftSaveOutcomeView result(
      DraftSaveOutcomeKindView kind, {
      String? lease,
      String? reference,
      int? fd,
      String? scope,
      String? value,
      PreparedFileView? prepared,
      DraftSaveSlotView? slot,
      FileErrorView? error,
    }) => DraftSaveOutcomeView(
      kind: kind,
      token: effect.token,
      lease: lease,
      reference: reference,
      fd: fd,
      identityScope: scope,
      identityValue: value,
      prepared: prepared,
      slot: slot,
      error: error,
    );

    final claim = claimDraftSaveEffect(token: effect.token);
    if (claim == null) return result(DraftSaveOutcomeKindView.skipped);
    try {
      switch (kind) {
        case DraftSaveEffectKindView.beginAccess:
          return result(
            DraftSaveOutcomeKindView.accessLease,
            lease: await _platform.beginAccess(effect.reference),
          );
        case DraftSaveEffectKindView.openFile:
          final file = await _openReadFile(effect.reference);
          return result(
            DraftSaveOutcomeKindView.fileOpened,
            fd: file.fd,
            scope: file.scope,
            value: file.value,
          );
        case DraftSaveEffectKindView.planSiblingStage:
          final slot = await _platform.planSiblingStage(
            effect.reference,
            operationId: effect.operationId!,
          );
          return result(
            DraftSaveOutcomeKindView.stagePlanned,
            slot: DraftSaveSlotView(
              reference: slot.reference,
              locationReference: slot.locationReference,
            ),
          );
        case DraftSaveEffectKindView.stageSiblingFile:
          final bytes = claim.bytes!;
          try {
            final file = await _platform.stageSiblingFile(
              effect.reference,
              bytes,
            );
            return result(
              DraftSaveOutcomeKindView.fileStaged,
              prepared: _preparedFileView(file),
            );
          } finally {
            bytes.fillRange(0, bytes.length, 0);
          }
        case DraftSaveEffectKindView.inspectSiblingStage:
          final slot = effect.slot!;
          final file = await _platform.inspectSiblingStage(
            slot.reference,
            locationReference: slot.locationReference,
          );
          return result(
            DraftSaveOutcomeKindView.stageInspected,
            prepared: file == null ? null : _preparedFileView(file),
          );
        case DraftSaveEffectKindView.discardSiblingStage:
          final slot = effect.slot!;
          await _platform.discardSiblingStage(
            slot.reference,
            locationReference: slot.locationReference,
          );
          return result(DraftSaveOutcomeKindView.stageDiscarded);
        case DraftSaveEffectKindView.publishIfUnchanged:
          final original = effect.expected!;
          final published = await _platform.publishFileIfUnchanged(
            effect.reference,
            prepared: effect.prepared!.reference,
            identityScope: original.identityScope,
            identityValue: original.identityValue,
            digest: original.digest,
            preparedDigest: effect.preparedDigest!,
          );
          final status = switch (published.status) {
            FilePublicationStatus.published =>
              DraftSaveOutcomeKindView.published,
            FilePublicationStatus.conditionFailed =>
              DraftSaveOutcomeKindView.conditionFailed,
            FilePublicationStatus.unsupported =>
              DraftSaveOutcomeKindView.unsupported,
            FilePublicationStatus.notPublished =>
              DraftSaveOutcomeKindView.notPublished,
            FilePublicationStatus.unknown => DraftSaveOutcomeKindView.unknown,
          };
          return result(
            status,
            reference: published.reference,
            error: published.error == null ? null : _fileError(published.error),
          );
        case DraftSaveEffectKindView.endAccess:
        case DraftSaveEffectKindView.releaseReference:
          return null;
      }
    } on Exception catch (exception) {
      if (exception is! MissingPluginException &&
          exception is! PlatformException) {
        rethrow;
      }
      final code = exception is PlatformException
          ? exception.code
          : 'unsupported';
      final error = _fileError(code);
      final response = switch (kind) {
        DraftSaveEffectKindView.planSiblingStage =>
          DraftSaveOutcomeKindView.stagePlanned,
        DraftSaveEffectKindView.stageSiblingFile =>
          DraftSaveOutcomeKindView.stageFailed,
        DraftSaveEffectKindView.inspectSiblingStage =>
          DraftSaveOutcomeKindView.stageInspected,
        DraftSaveEffectKindView.discardSiblingStage =>
          DraftSaveOutcomeKindView.stageDiscarded,
        DraftSaveEffectKindView.publishIfUnchanged =>
          code == 'unsupported'
              ? DraftSaveOutcomeKindView.unsupported
              : DraftSaveOutcomeKindView.unknown,
        _ => DraftSaveOutcomeKindView.accessFailed,
      };
      return result(response, error: error);
    }
  }

  PreparedFileView _preparedFileView(PreparedSiblingFile file) =>
      PreparedFileView(
        reference: file.reference,
        identityScope: file.scope,
        identityValue: file.value,
        locationReference: file.location,
      );
}
