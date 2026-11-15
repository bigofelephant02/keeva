use crate::{Status, bytes, guard};
use std::io::Cursor;
use zeroize::{Zeroize, Zeroizing};

const MAX_ENCODED: usize = 16 * 1024 * 1024;

/// Input and output are borrowed for the call. The output is UTF-8 without a terminator.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_decode_qr_image(
    input: *const u8,
    input_len: usize,
    output: *mut u8,
    capacity: usize,
    written: *mut usize,
) -> u32 {
    guard(|| {
        if output.is_null() || written.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { written.write(0) };
        let input = unsafe { bytes(input, input_len, MAX_ENCODED)? };
        let mut reader = image::ImageReader::new(Cursor::new(input))
            .with_guessed_format()
            .map_err(|_| Status::InvalidArgument)?;
        let mut limits = image::Limits::default();
        limits.max_image_width = Some(4096);
        limits.max_image_height = Some(4096);
        limits.max_alloc = Some(80 * 1024 * 1024);
        reader.limits(limits);
        let mut pixels = reader
            .decode()
            .map_err(|_| Status::InvalidArgument)?
            .into_luma8();
        let mut decoder = quircs::Quirc::default();
        let mut unique = None;
        let mut ambiguous = false;
        for code in decoder.identify(pixels.width() as usize, pixels.height() as usize, &pixels) {
            let Some(code) = code.ok().and_then(|code| code.decode().ok()) else {
                continue;
            };
            let payload = Zeroizing::new(code.payload);
            if payload.is_empty() || std::str::from_utf8(&payload).is_err() {
                continue;
            }
            match &unique {
                Some(first) if first != &payload => {
                    ambiguous = true;
                    break;
                }
                None => unique = Some(payload),
                _ => {}
            }
        }
        pixels.as_mut().zeroize();
        if ambiguous {
            return Err(Status::InvalidArgument);
        }
        let payload = unique.ok_or(Status::NotFound)?;
        if payload.len() > capacity {
            Err(Status::ResourceLimit)
        } else {
            unsafe {
                std::ptr::copy_nonoverlapping(payload.as_ptr(), output, payload.len());
                written.write(payload.len());
            }
            Ok(())
        }
    })
}
