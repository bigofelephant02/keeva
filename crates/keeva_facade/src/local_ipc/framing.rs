//! Chrome Native Messaging 4-byte little-endian framing helpers.

use std::io::{Read, Write};

use keeva_platform::FileError;
use zeroize::Zeroizing;

use super::MAX_FRAME_SIZE;

pub(crate) fn encode_frame(payload: &[u8]) -> Result<Zeroizing<Vec<u8>>, FileError> {
    if payload.len() > MAX_FRAME_SIZE {
        return Err(FileError::TooLarge);
    }
    let len = u32::try_from(payload.len()).map_err(|_| FileError::TooLarge)?;
    let mut frame = Zeroizing::new(Vec::with_capacity(4 + payload.len()));
    frame.extend_from_slice(&len.to_le_bytes());
    frame.extend_from_slice(payload);
    Ok(frame)
}

#[allow(dead_code)]
pub(crate) fn read_frame(reader: &mut impl Read) -> Result<Option<Zeroizing<Vec<u8>>>, FileError> {
    let mut header = [0u8; 4];
    let mut offset = 0usize;
    while offset < header.len() {
        match reader.read(&mut header[offset..]) {
            Ok(0) => {
                if offset == 0 {
                    return Ok(None);
                }
                return Err(FileError::Io);
            }
            Ok(n) => offset += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => return Err(FileError::Io),
        }
    }
    let count = u32::from_le_bytes(header) as usize;
    if count > MAX_FRAME_SIZE {
        return Err(FileError::TooLarge);
    }
    let mut payload = Zeroizing::new(vec![0u8; count]);
    let mut body_offset = 0usize;
    while body_offset < count {
        match reader.read(&mut payload[body_offset..]) {
            Ok(0) => return Err(FileError::Io),
            Ok(n) => body_offset += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => return Err(FileError::Io),
        }
    }
    Ok(Some(payload))
}

#[allow(dead_code)]
pub(crate) fn write_frame(writer: &mut impl Write, payload: &[u8]) -> Result<(), FileError> {
    let frame = encode_frame(payload)?;
    let mut offset = 0usize;
    while offset < frame.len() {
        match writer.write(&frame[offset..]) {
            Ok(0) => return Err(FileError::Io),
            Ok(n) => offset += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => return Err(FileError::Io),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn framing_preserves_boundaries_and_rejects_truncation_and_oversize() {
        let mut cursor = Cursor::new(vec![2, 0, 0, 0, 0, 255, 1, 0, 0, 0, 17]);
        assert_eq!(
            read_frame(&mut cursor).unwrap().unwrap().as_slice(),
            &[0, 255]
        );
        assert_eq!(read_frame(&mut cursor).unwrap().unwrap().as_slice(), &[17]);
        assert!(read_frame(&mut cursor).unwrap().is_none());

        for bad in [&[1u8, 0][..], &[2, 0, 0, 0][..], &[2, 0, 0, 0, 7][..]] {
            let mut bad_cursor = Cursor::new(bad);
            assert_eq!(read_frame(&mut bad_cursor), Err(FileError::Io));
        }

        let mut oversize_hdr = Cursor::new(vec![1u8, 128, 1, 0]);
        assert_eq!(read_frame(&mut oversize_hdr), Err(FileError::TooLarge));

        let big = vec![0xABu8; MAX_FRAME_SIZE + 1];
        assert_eq!(encode_frame(&big).unwrap_err(), FileError::TooLarge);

        let max_payload: Vec<u8> = (0..MAX_FRAME_SIZE).map(|i| (i & 0xFF) as u8).collect();
        let mut wire = Vec::new();
        write_frame(&mut wire, &max_payload).unwrap();
        let mut rd = Cursor::new(wire);
        assert_eq!(
            read_frame(&mut rd).unwrap().unwrap().as_slice(),
            max_payload.as_slice()
        );
    }
}
