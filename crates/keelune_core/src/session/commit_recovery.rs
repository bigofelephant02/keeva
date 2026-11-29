//! Reconcile a submitted save with authenticated observations after interruption.
use super::FileIdentity;

#[derive(Clone, Debug, PartialEq, Eq)]
struct FileVersion {
    identity: FileIdentity,
    digest: [u8; 32],
}

struct Submission {
    original: FileVersion,
    staged: FileVersion,
}

#[derive(Debug, PartialEq, Eq)]
enum Decision {
    Finish,
    RetryConditionally,
    StopConflict,
    WaitForReadableSource,
    StageUnavailable,
}

impl Submission {
    fn reconcile(&self, target: Option<&FileVersion>, stage: Option<&FileVersion>) -> Decision {
        let Some(target) = target else {
            return Decision::WaitForReadableSource;
        };
        if target == &self.staged {
            return Decision::Finish;
        }
        if target != &self.original {
            return Decision::StopConflict;
        }
        if stage == Some(&self.staged) {
            Decision::RetryConditionally
        } else {
            Decision::StageUnavailable
        }
    }
}

#[test]
fn reconciles_only_the_authenticated_original_or_the_same_staged_file() {
    fn file(name: &str, value: u8) -> FileVersion {
        FileVersion {
            identity: FileIdentity {
                scope: "synthetic-volume".into(),
                value: name.into(),
            },
            digest: [value; 32],
        }
    }

    let original = file("original", 1);
    let staged = file("staged", 2);
    let submission = Submission {
        original: original.clone(),
        staged: staged.clone(),
    };
    assert_eq!(
        submission.reconcile(Some(&original), Some(&staged)),
        Decision::RetryConditionally
    );
    assert_eq!(
        submission.reconcile(Some(&staged), Some(&staged)),
        Decision::Finish
    );
    assert_eq!(submission.reconcile(Some(&staged), None), Decision::Finish);
    assert_eq!(
        submission.reconcile(Some(&file("original", 3)), Some(&staged)),
        Decision::StopConflict
    );
    assert_eq!(
        submission.reconcile(Some(&file("replacement", 2)), None),
        Decision::StopConflict
    );
    assert_eq!(
        submission.reconcile(Some(&original), Some(&file("staged", 3))),
        Decision::StageUnavailable
    );
    assert_eq!(
        submission.reconcile(None, Some(&staged)),
        Decision::WaitForReadableSource
    );
}
