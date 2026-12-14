//! File grants, checked identity and decryption flow.
use super::*;

mod decode;
mod offline;
mod read_finish;
mod receipts;
mod record;
#[cfg(test)]
mod tests;
mod unlock;

use decode::{AuthenticatedRead, Decoded, take_matching_inspected_remote};
pub(in crate::session) use decode::{CheckedHeader, CreatedMetadata};
use offline::stored_selection;
