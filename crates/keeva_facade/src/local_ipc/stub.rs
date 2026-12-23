use keeva_platform::FileError;
use zeroize::Zeroizing;

use super::EventSink;

pub(crate) struct LocalIpcServer;

impl LocalIpcServer {
    pub(crate) fn new(_on_event: EventSink) -> Self {
        Self
    }

    pub(crate) fn listen(&self, _endpoint: &str) -> Result<(), FileError> {
        Err(FileError::Unsupported)
    }

    pub(crate) fn stop(&self, _endpoint: &str) -> Result<(), FileError> {
        Err(FileError::Unsupported)
    }

    pub(crate) fn send(
        &self,
        _connection_id: &str,
        _bytes: Zeroizing<Vec<u8>>,
    ) -> Result<(), FileError> {
        Err(FileError::Unsupported)
    }

    pub(crate) fn close(&self, _connection_id: &str) -> Result<(), FileError> {
        Err(FileError::Unsupported)
    }

    pub(crate) fn shutdown(&self) {}
}
