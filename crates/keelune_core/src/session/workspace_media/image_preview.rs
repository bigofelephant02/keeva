//! Bound declared raster dimensions before handing compressed bytes to the UI.
//! This is an admission check, not a decoder or a complete file validator.
const MAX_COMPRESSED_BYTES: usize = 10 * 1024 * 1024;
const MAX_DIMENSION: u32 = 4096;
const MAX_PIXELS: u32 = 16 * 1024 * 1024;

pub(super) fn supported(name: &str, bytes: &[u8]) -> bool {
    if bytes.len() > MAX_COMPRESSED_BYTES {
        return false;
    }
    let Some((_, extension)) = name.rsplit_once('.') else {
        return false;
    };
    let dimensions = match extension.to_ascii_lowercase().as_str() {
        "png" => png(bytes),
        "jpg" | "jpeg" => jpeg(bytes),
        "webp" => webp(bytes),
        _ => None,
    };
    dimensions.is_some_and(|(width, height)| {
        (1..=MAX_DIMENSION).contains(&width)
            && (1..=MAX_DIMENSION).contains(&height)
            && width * height <= MAX_PIXELS
    })
}

fn png(bytes: &[u8]) -> Option<(u32, u32)> {
    const MAX_HEADERS_BEFORE_DATA: usize = 64;
    const MAX_TOTAL_HEADERS: usize = 4096;
    let mut chunks = bytes.strip_prefix(b"\x89PNG\r\n\x1a\n")?;
    let (kind, header, rest) = png_chunk(chunks)?;
    if kind != b"IHDR" || header.len() != 13 {
        return None;
    }
    let dimensions = (
        u32::from_be_bytes(header.get(..4)?.try_into().ok()?),
        u32::from_be_bytes(header.get(4..8)?.try_into().ok()?),
    );
    chunks = rest;
    let mut has_image_data = false;
    for index in 1..MAX_TOTAL_HEADERS {
        if !has_image_data && index >= MAX_HEADERS_BEFORE_DATA {
            return None;
        }
        let (kind, payload, rest) = png_chunk(chunks)?;
        match kind {
            b"IHDR" | b"acTL" | b"fcTL" | b"fdAT" => return None,
            b"IDAT" => has_image_data |= !payload.is_empty(),
            b"IEND" => {
                return (has_image_data && payload.is_empty() && rest.is_empty())
                    .then_some(dimensions);
            }
            _ => {}
        }
        chunks = rest;
    }
    None
}

fn png_chunk(bytes: &[u8]) -> Option<(&[u8; 4], &[u8], &[u8])> {
    let length = u32::from_be_bytes(bytes.get(..4)?.try_into().ok()?) as usize;
    let kind = bytes.get(4..8)?.try_into().ok()?;
    let (payload, remainder) = bytes.get(8..)?.split_at_checked(length)?;
    Some((kind, payload, remainder.get(4..)?)) // Skip CRC; the decoder verifies it.
}

fn jpeg(bytes: &[u8]) -> Option<(u32, u32)> {
    let mut remaining = bytes.strip_prefix(b"\xff\xd8")?;
    let mut dimensions = None;
    let mut in_scan = false;
    let mut has_scan = false;
    for _ in 0..512 {
        let (marker, rest) = jpeg_marker(remaining, in_scan)?;
        remaining = rest;
        match marker {
            0xd9 => {
                return (has_scan && remaining.is_empty())
                    .then_some(dimensions)
                    .flatten();
            }
            0xd0..=0xd7 if in_scan => continue,
            0xd0..=0xd8 => return None,
            0x01 => {
                in_scan = false; // TEM has no length field.
                continue;
            }
            _ => {}
        }
        let length = u16::from_be_bytes(remaining.get(..2)?.try_into().ok()?) as usize;
        let (segment, rest) = remaining.split_at_checked(length)?;
        let payload = segment.get(2..)?;
        remaining = rest;
        in_scan = false;
        match marker {
            0xc0..=0xc2 => {
                if dimensions.is_some() {
                    return None;
                }
                let height = u16::from_be_bytes(payload.get(1..3)?.try_into().ok()?);
                let width = u16::from_be_bytes(payload.get(3..5)?.try_into().ok()?);
                let components = usize::from(*payload.get(5)?);
                if components == 0 || payload.len() != 6 + 3 * components {
                    return None;
                }
                dimensions = Some((width.into(), height.into()));
            }
            // Reject other frame types, DNL (deferred height), and hierarchical mode.
            0xc3 | 0xc5..=0xc7 | 0xc9..=0xcb | 0xcd..=0xcf | 0xdc | 0xde | 0xdf => return None,
            0xda if dimensions.is_some() && payload.len() >= 6 => {
                has_scan = true;
                in_scan = true;
            }
            0xda => return None,
            _ => {}
        }
    }
    None
}

fn jpeg_marker(mut bytes: &[u8], in_scan: bool) -> Option<(u8, &[u8])> {
    loop {
        if in_scan {
            let marker_start = bytes.iter().position(|&byte| byte == 0xff)?;
            bytes = bytes.get(marker_start..)?;
        }
        let rest = bytes.strip_prefix(b"\xff")?;
        let marker_index = rest.iter().position(|&byte| byte != 0xff)?;
        let (&marker, rest) = rest.get(marker_index..)?.split_first()?;
        match marker {
            0 if in_scan => bytes = rest, // Stuffed FF in entropy-coded data.
            0 => return None,
            _ => return Some((marker, rest)),
        }
    }
}

fn webp(bytes: &[u8]) -> Option<(u32, u32)> {
    let riff = bytes.strip_prefix(b"RIFF")?;
    let riff_size = u32::from_le_bytes(riff.get(..4)?.try_into().ok()?) as usize;
    let payload = riff.get(4..)?;
    if riff_size != payload.len() {
        return None;
    }
    let chunk = payload.strip_prefix(b"WEBP")?;
    let (kind, payload) = chunk.split_at_checked(4)?;
    let length = u32::from_le_bytes(payload.get(..4)?.try_into().ok()?) as usize;
    let (frame, padding) = payload.get(4..)?.split_at_checked(length)?;
    if padding.len() != length % 2 || padding.iter().any(|&byte| byte != 0) {
        return None;
    }
    match kind {
        b"VP8 " => vp8(frame),
        b"VP8L" => vp8l(frame),
        _ => None, // Extended containers and animation require a different check.
    }
}

fn vp8(frame: &[u8]) -> Option<(u32, u32)> {
    let tag = u32::from_le_bytes([*frame.first()?, *frame.get(1)?, *frame.get(2)?, 0]);
    if tag & 1 != 0
        || (tag >> 1) & 7 > 3
        || (tag >> 5) as usize > frame.len().checked_sub(10)?
        || frame.get(3..6)? != b"\x9d\x01\x2a"
    {
        return None;
    }
    let width = u16::from_le_bytes(frame.get(6..8)?.try_into().ok()?) & 0x3fff;
    let height = u16::from_le_bytes(frame.get(8..10)?.try_into().ok()?) & 0x3fff;
    Some((width.into(), height.into()))
}

fn vp8l(frame: &[u8]) -> Option<(u32, u32)> {
    let payload = frame.strip_prefix(b"\x2f")?;
    let header = u32::from_le_bytes(payload.get(..4)?.try_into().ok()?);
    (header >> 29 == 0).then_some(((header & 0x3fff) + 1, ((header >> 14) & 0x3fff) + 1))
}
