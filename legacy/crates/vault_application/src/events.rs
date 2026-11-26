//! Bounded invalidation journal. No subscriber/callback lifetime or unbounded queue.
use std::collections::VecDeque;
use vault_domain::{CoreError, HostCursor, HostEvent, HostEventBatch};

pub const EVENT_RETENTION: usize = 256;
pub const MAX_EVENT_BATCH: usize = 64;

#[derive(Default)]
pub(crate) struct Journal {
    pub(crate) stream: u64,
    sequence: u64,
    evicted_through: u64,
    events: VecDeque<HostEvent>,
}

impl Journal {
    #[cfg(test)]
    pub(crate) fn retained_count(&self) -> usize {
        self.events.len()
    }
    pub(crate) fn cursor(&self) -> HostCursor {
        HostCursor {
            stream: self.stream,
            sequence: self.sequence,
        }
    }

    pub(crate) fn changed(&mut self) -> Result<(), CoreError> {
        let sequence = crate::allocate_handle()?;
        if self.events.len() == EVENT_RETENTION {
            self.evicted_through = self.events.pop_front().ok_or(CoreError::Internal)?.sequence;
        }
        self.events.push_back(HostEvent { sequence });
        self.sequence = sequence;
        Ok(())
    }

    pub(crate) fn poll(
        &self,
        after: HostCursor,
        limit: usize,
    ) -> Result<HostEventBatch, CoreError> {
        if limit == 0 || limit > MAX_EVENT_BATCH {
            return Err(CoreError::InvalidArgument);
        }
        let bootstrap = after == HostCursor::default();
        if !bootstrap && after.stream != self.stream {
            return Err(CoreError::InvalidHandle);
        }
        if !bootstrap && after.sequence > self.sequence {
            return Err(CoreError::InvalidArgument);
        }
        let watermark = self.cursor();
        if bootstrap || after.sequence < self.evicted_through {
            return Ok(HostEventBatch {
                cursor: watermark,
                watermark,
                resync_required: true,
                events: vec![],
            });
        }
        let events: Vec<_> = self
            .events
            .iter()
            .filter(|e| e.sequence > after.sequence)
            .take(limit)
            .copied()
            .collect();
        let sequence = events.last().map_or(after.sequence, |e| e.sequence);
        Ok(HostEventBatch {
            cursor: HostCursor {
                stream: self.stream,
                sequence,
            },
            watermark,
            resync_required: false,
            events,
        })
    }
}
