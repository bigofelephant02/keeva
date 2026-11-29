part of 'effect_host.dart';

extension DraftAttachmentHost on EffectHost {
  Future<DraftAttachmentReplyView> runDraftAttachment(
    DraftAttachmentReplyView request,
  ) => _runFileWorkflow(
    request,
    (reply) => reply.effects,
    (outcome) => workspaceReportDraftAttachment(outcome: outcome),
  );

  Future<CredentialPickerReplyView> runCredentialKeyFile(
    CredentialPickerReplyView request,
  ) => _runFileWorkflow(
    request,
    (reply) => reply.effects,
    (outcome) => workspaceReportCredentialKeyFile(outcome: outcome),
  );

  Future<T> _runFileWorkflow<T>(
    T request,
    List<EffectView> Function(T) effects,
    Future<T> Function(OutcomeView) report,
  ) {
    final job = _driveFileWorkflow(request, effects, report);
    final finished = job.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _accepted.add(finished);
    return job.whenComplete(() => _accepted.remove(finished));
  }

  Future<T> _driveFileWorkflow<T>(
    T reply,
    List<EffectView> Function(T) effects,
    Future<T> Function(OutcomeView) report,
  ) async {
    var result = reply;
    for (final effect in effects(reply)) {
      final outcome = await _execute(effect);
      if (outcome != null) {
        result = await _driveFileWorkflow(
          await report(outcome),
          effects,
          report,
        );
      }
    }
    return result;
  }
}
