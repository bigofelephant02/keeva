use super::*;

impl Core {
    pub(in crate::session) fn report_access_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        match outcome {
            Outcome::OpenFilePicked { token, result } => {
                self.handle_access_selection_receipt(token, ReceiptKind::Pick, result, system_error)
            }
            Outcome::ReferenceCreated { token, result } => self.handle_access_selection_receipt(
                token,
                ReceiptKind::Drop,
                result.map(Some),
                system_error,
            ),
            Outcome::FileRead { token, result } => self.handle_access_read_receipt(
                token,
                result.map(SourceRead::from),
                system_error,
                now_ms,
            ),
            _ => Reply::default(),
        }
    }

    fn take_access_job(
        &self,
        s: &mut State,
        token: Token,
        kind: ReceiptKind,
        incoming_ref: Option<&str>,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> Option<Job> {
        let accepted = s
            .access
            .inflight
            .get(&token)
            .is_some_and(|job| job.kind == kind);
        let job = accepted.then(|| s.access.inflight.remove(&token)).flatten();
        if job.is_some() {
            s.tokens.remove(token);
        }
        let Some(job) = job else {
            if let Some(reference) = incoming_ref {
                self.release_access_refs(s, vec![reference.to_owned()], reply);
            }
            return None;
        };
        if s.epoch != job.epoch || s.access.stopped || matches!(job.task, Task::Revoked) {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    job.op,
                    DiagnosticStage::LateReceipt,
                    DiagnosticOutcome::Revoked,
                    job.op_id,
                )
                .vault(job.vault_id.clone())
                .related_op(job.related_op_id)
                .system_error(system_error),
            );
            let mut refs = job
                .file
                .into_iter()
                .filter_map(|file| file.source.local_reference().map(str::to_owned))
                .collect::<Vec<_>>();
            if let Some(reference) = incoming_ref {
                refs.push(reference.to_owned());
            }
            self.release_access_refs(s, refs, reply);
            return None;
        }
        Some(job)
    }

    fn handle_access_selection_receipt(
        &self,
        token: Token,
        kind: ReceiptKind,
        result: Result<Option<FileSelection>, FileError>,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let mut reply = Reply::default();
        self.edit_access(&mut reply, |s, reply| {
            let incoming_ref = result
                .as_ref()
                .ok()
                .and_then(|file| file.as_ref().map(|file| file.reference.as_str()));
            let Some(job) = self.take_access_job(s, token, kind, incoming_ref, system_error, reply)
            else {
                return;
            };
            let stage = if kind == ReceiptKind::Drop {
                DiagnosticStage::ReferenceResolve
            } else {
                DiagnosticStage::SystemPick
            };
            match result {
                Ok(Some(file)) if matches!(job.task, Task::ChooseKey) => {
                    self.apply_selected_key_file(s, &job, file, reply);
                }
                Ok(Some(file)) => {
                    self.apply_selected_vault(s, job, stage, file, reply);
                }
                Ok(None) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            job.op,
                            DiagnosticStage::SystemPick,
                            DiagnosticOutcome::Cancelled,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone())
                        .related_op(job.related_op_id),
                    );
                }
                Err(raw_err) => {
                    self.record_access_selection_error(
                        s,
                        &job,
                        stage,
                        raw_err,
                        system_error,
                        reply,
                    );
                }
            }
        });
        reply
    }

    fn apply_selected_key_file(
        &self,
        s: &mut State,
        job: &Job,
        file: FileSelection,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                job.op,
                DiagnosticStage::SystemPick,
                DiagnosticOutcome::Succeeded,
                job.op_id,
            )
            .vault(job.vault_id.clone()),
        );
        let reference = file.reference.clone();
        self.change_key(s, Some(file), reply);
        self.release_access_refs(s, vec![reference], reply);
    }

    fn apply_selected_vault(
        &self,
        s: &mut State,
        job: Job,
        stage: DiagnosticStage,
        file: FileSelection,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                job.op,
                stage,
                DiagnosticOutcome::Succeeded,
                job.op_id,
            )
            .vault(job.vault_id.clone())
            .related_op(job.related_op_id)
            .meta(DiagnosticMeta {
                writable: file.writable,
                ..DiagnosticMeta::default()
            }),
        );
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                job.op,
                DiagnosticStage::FileRead,
                DiagnosticOutcome::Started,
                job.op_id,
            )
            .vault(job.vault_id.clone())
            .related_op(job.related_op_id),
        );
        s.begin(self, job, SourceSelection::from(file), reply);
    }

    fn record_access_selection_error(
        &self,
        s: &mut State,
        job: &Job,
        stage: DiagnosticStage,
        raw_err: FileError,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        if let Some(id) = job.vault_id.as_ref() {
            s.access.last_failure_op_id.insert(id.clone(), job.op_id);
        }
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::ERROR,
                job.op,
                stage,
                DiagnosticOutcome::Failed,
                job.op_id,
            )
            .vault(job.vault_id.clone())
            .related_op(job.related_op_id)
            .reason(Some(reason_from_file_error(raw_err)))
            .system_error(system_error),
        );
        self.file_failure(s, &job.task, file_error(raw_err), reply);
        if let Some(file) = job.file.as_ref() {
            self.release_access_refs(
                s,
                file.source
                    .local_reference()
                    .map(str::to_owned)
                    .into_iter()
                    .collect(),
                reply,
            );
        }
    }

    pub(super) fn handle_access_read_receipt(
        &self,
        token: Token,
        result: Result<SourceRead, FileError>,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let opened = self.edit_access(&mut reply, |s, reply| {
            let mut job =
                self.take_access_job(s, token, ReceiptKind::Read, None, system_error, reply)?;
            match result {
                Err(raw_err) => {
                    self.record_access_read_failure(s, job, raw_err, system_error, reply);
                    None
                }
                Ok(read) => self.accept_access_read_bytes(s, token, &mut job, read, reply),
            }
        });
        let Some((job, read)) = opened else {
            return reply;
        };
        self.finish_access_read(token, job, read, now_ms, reply)
    }

    fn record_access_read_failure(
        &self,
        s: &mut State,
        job: Job,
        raw_err: FileError,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        let stage = match raw_err {
            FileError::TooLarge => DiagnosticStage::PreflightSize,
            _ => DiagnosticStage::FileRead,
        };
        if let Some(id) = job.vault_id.as_ref() {
            s.access.last_failure_op_id.insert(id.clone(), job.op_id);
        }
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::ERROR,
                job.op,
                stage,
                DiagnosticOutcome::Failed,
                job.op_id,
            )
            .vault(job.vault_id.clone())
            .related_op(job.related_op_id)
            .reason(Some(reason_from_file_error(raw_err)))
            .system_error(system_error),
        );
        self.file_failure(s, &job.task, file_error(raw_err), reply);
        if let Some(file) = job.file {
            self.release_access_refs(
                s,
                file.source
                    .local_reference()
                    .map(str::to_owned)
                    .into_iter()
                    .collect(),
                reply,
            );
        }
    }
}
