use std::convert::TryFrom;

use byteorder::{ByteOrder, LittleEndian};
use hex_literal::hex;
use thiserror::Error;
use zeroize::Zeroizing;

pub const HMAC_KEY_END: [u8; 1] = hex!("01");

/// Read from a HMAC block stream into a raw buffer
pub(crate) fn read_hmac_block_stream(
    data: &[u8],
    key: &[u8; 64],
) -> Result<Vec<u8>, BlockStreamError> {
    // keepassxc src/streams/HmacBlockStream.cpp

    let mut out = Vec::new();

    let mut pos = 0;
    let mut block_index: u64 = 0;

    while pos < data.len() {
        let hmac_end = pos.checked_add(32).ok_or(BlockStreamError::Eof)?;
        let size_end = pos.checked_add(36).ok_or(BlockStreamError::Eof)?;
        let hmac = data.get(pos..hmac_end).ok_or(BlockStreamError::Eof)?;
        let size_bytes = data.get(hmac_end..size_end).ok_or(BlockStreamError::Eof)?;
        let size = usize::try_from(LittleEndian::read_u32(size_bytes)).map_err(|_| BlockStreamError::Eof)?;
        let block_end = size_end.checked_add(size).ok_or(BlockStreamError::Eof)?;
        let block = data.get(size_end..block_end).ok_or(BlockStreamError::Eof)?;

        // verify block hmac
        let hmac_block_key = get_hmac_block_key(block_index, key);
        let mut block_index_buf = [0u8; 8];
        LittleEndian::write_u64(&mut block_index_buf, block_index);

        #[allow(clippy::expect_used)] // Block stream key is always correctly sized, so this can't fail
        if hmac
            != crate::crypt::calculate_hmac(&[&block_index_buf, size_bytes, block], &*hmac_block_key)
                .expect("Block stream key always correctly sized")
                .as_slice()
        {
            return Err(BlockStreamError::BlockHashMismatch { block_index });
        }

        pos = block_end;
        block_index += 1;

        if size == 0 {
            break;
        }

        out.extend_from_slice(block);
    }

    Ok(out)
}

#[cfg(feature = "save_kdbx4")]
/// Write a raw buffer as a HMAC block stream
pub(crate) fn write_hmac_block_stream(data: &[u8], key: &[u8; 64]) -> Vec<u8> {
    let mut out = Vec::new();

    let mut pos = 0;
    let mut block_index = 0;

    while pos < data.len() {
        let size = data.len() - pos;

        #[allow(clippy::indexing_slicing)] // we check slice length at the beginning of the loop
        let block = &data[pos..(pos + size)];

        let mut size_bytes: Vec<u8> = vec![0; 4];
        LittleEndian::write_u32(&mut size_bytes, size as u32);

        // Generate block hmac
        let hmac_block_key = get_hmac_block_key(block_index, key);
        let mut block_index_buf = [0u8; 8];
        LittleEndian::write_u64(&mut block_index_buf, block_index);

        #[allow(clippy::expect_used)] // Block stream key is always correctly sized, so this can't fail
        let hmac = crate::crypt::calculate_hmac(&[&block_index_buf, &size_bytes, block], &*hmac_block_key)
            .expect("Block stream key always correctly sized");

        pos += 36 + size;
        block_index += 1;

        out.extend_from_slice(&*hmac);
        out.extend_from_slice(&size_bytes);
        out.extend_from_slice(block);
    }

    // the end of the HMAC block stream should be an empty block, but with a valid HMAC
    let hmac_block_key = get_hmac_block_key(block_index, key);
    let mut block_index_buf = [0u8; 8];
    LittleEndian::write_u64(&mut block_index_buf, block_index);

    let size_bytes = vec![0; 4];

    #[allow(clippy::expect_used)] // Block stream key is always correctly sized, so this can't fail
    let hmac = crate::crypt::calculate_hmac(&[&block_index_buf, &size_bytes, &[]], &*hmac_block_key)
        .expect("Block stream key always correctly sized");

    out.extend_from_slice(&*hmac);
    out.extend_from_slice(&size_bytes);

    out
}

/// Emit the same single data block and authenticated terminator as the legacy
/// writer, borrowing ciphertext instead of constructing a complete framed Vec.
#[cfg(feature = "save_kdbx4")]
pub(crate) fn write_hmac_block_stream_to(
    data: &[u8],
    key: &[u8; 64],
    writer: &mut dyn std::io::Write,
) -> std::io::Result<()> {
    fn emit(
        block: &[u8],
        index: u64,
        key: &[u8; 64],
        writer: &mut dyn std::io::Write,
    ) -> std::io::Result<()> {
        let size = u32::try_from(block.len())
            .map_err(|_| std::io::Error::from(std::io::ErrorKind::FileTooLarge))?
            .to_le_bytes();
        let index_bytes = index.to_le_bytes();
        let block_key = get_hmac_block_key(index, key);
        #[allow(clippy::expect_used)] // Same fixed-size HMAC key as legacy writer.
        let hmac = crate::crypt::calculate_hmac(&[&index_bytes, &size, block], &*block_key)
            .expect("Block stream key always correctly sized");
        writer.write_all(&*hmac)?;
        writer.write_all(&size)?;
        // Chunking only bounds writes; it does not change the on-disk block.
        for chunk in block.chunks(64 * 1024) {
            writer.write_all(chunk)?;
        }
        Ok(())
    }
    let terminal_index = if data.is_empty() {
        0
    } else {
        emit(data, 0, key, writer)?;
        1
    };
    emit(&[], terminal_index, key, writer)
}

#[cfg(all(test, feature = "save_kdbx4"))]
mod keeplune_tests {
    use super::*;
    use std::io::{self, Write};

    #[test]
    fn keeplune_streamed_hmac_matches_legacy_bytes_and_reader_across_write_chunks() {
        let key = [7; 64];
        for length in [0, 1, 15, 16, 65535, 65536, 65537, 2 * 1024 * 1024 + 17] {
            let data: Vec<u8> = (0..length).map(|index| (index % 251) as u8).collect();
            let expected = write_hmac_block_stream(&data, &key);
            let mut actual = Vec::new();
            write_hmac_block_stream_to(&data, &key, &mut actual).unwrap();
            assert_eq!(actual, expected);
            assert_eq!(read_hmac_block_stream(&actual, &key).unwrap(), data);
        }
        struct Discard { total: usize, largest_write: usize }
        impl Write for Discard {
            fn write(&mut self, input: &[u8]) -> io::Result<usize> {
                self.total += input.len();
                self.largest_write = self.largest_write.max(input.len());
                Ok(input.len())
            }
            fn flush(&mut self) -> io::Result<()> { Ok(()) }
        }
        let data = vec![7; 4 * 1024 * 1024];
        let mut sink = Discard { total: 0, largest_write: 0 };
        write_hmac_block_stream_to(&data, &key, &mut sink).unwrap();
        assert_eq!(sink.total, data.len() + 72);
        assert_eq!(sink.largest_write, 64 * 1024);
    }

    #[test]
    fn keeplune_streamed_hmac_handles_short_interrupted_zero_and_failed_writes() {
        struct Sink {
            bytes: Vec<u8>,
            fail_at: usize,
            interrupted: bool,
            zero: bool,
        }
        impl Write for Sink {
            fn write(&mut self, input: &[u8]) -> io::Result<usize> {
                if self.interrupted {
                    self.interrupted = false;
                    return Err(io::ErrorKind::Interrupted.into());
                }
                if self.zero { return Ok(0); }
                if self.bytes.len() == self.fail_at {
                    return Err(io::ErrorKind::PermissionDenied.into());
                }
                let count = input.len().min(7).min(self.fail_at - self.bytes.len());
                self.bytes.extend_from_slice(&input[..count]);
                Ok(count)
            }
            fn flush(&mut self) -> io::Result<()> { Ok(()) }
        }
        let key = [7; 64];
        let data = vec![19; 65537];
        let expected = write_hmac_block_stream(&data, &key);
        // Both data/terminal tags and lengths, plus a payload chunk boundary.
        for fail_at in [0, 1, 31, 32, 35, 36, 37, 65571, 65572, 65573, 65574, 65604, 65608] {
            let mut sink = Sink { bytes: Vec::new(), fail_at, interrupted: true, zero: false };
            let error = write_hmac_block_stream_to(&data, &key, &mut sink).unwrap_err();
            assert_eq!(error.kind(), io::ErrorKind::PermissionDenied);
            assert_eq!(sink.bytes, expected[..fail_at]);
        }
        let mut sink = Sink { bytes: Vec::new(), fail_at: usize::MAX, interrupted: true, zero: false };
        write_hmac_block_stream_to(&data, &key, &mut sink).unwrap();
        assert_eq!(sink.bytes, expected);
        sink.zero = true;
        assert_eq!(write_hmac_block_stream_to(&data, &key, &mut sink).unwrap_err().kind(), io::ErrorKind::WriteZero);
    }
}

pub(crate) fn get_hmac_block_key(block_index: u64, key: &[u8; 64]) -> Zeroizing<[u8; 64]> {
    let mut buf = [0u8; 8];
    LittleEndian::write_u64(&mut buf, block_index);
    crate::crypt::calculate_sha512(&[&buf, key])
}

/// Errors reading from the HMAC block stream
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum BlockStreamError {
    /// The HMAC of a block did not match the expected value, indicating that the data may be
    /// corrupted or tampered with.
    #[error("Block hash mismatch for block {}", block_index)]
    BlockHashMismatch {
        /// The index of the block that failed the HMAC verification
        block_index: u64,
    },

    /// The end of the file was reached unexpectedly while reading a block, indicating that the
    /// data may be incomplete or corrupted.
    #[error("unexpected end of file")]
    Eof,
}
