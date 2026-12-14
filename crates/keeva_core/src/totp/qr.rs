//! Shared, bounded TOTP recognition from PNG and JPEG images.
use std::fmt;

use zeroize::Zeroizing;

/// Input and decoder limits. These do not bound every third-party allocation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub max_bytes: usize,
    pub max_edge_px: u32,
    pub max_pixels: u64,
    /// Passed to `image::Limits::max_alloc` as the decoder allocation budget.
    pub max_decode_bytes: u64,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            max_bytes: 10 * 1024 * 1024,
            max_edge_px: 4096,
            max_pixels: 16_777_216,
            max_decode_bytes: 64 * 1024 * 1024,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DecodeError {
    TooLarge,
    UnsupportedFormat,
    InvalidImage,
    NoQrFound,
    NotOtpAuth,
    UnsupportedHotp,
    MultipleQrCodes,
    InvalidConfig,
}

/// Validated configuration; its URI is cleared when dropped.
pub struct DecodedTotp {
    pub uri: Zeroizing<String>,
    pub issuer: Option<String>,
    pub account: String,
    pub digits: u8,
    pub period: u32,
}

impl fmt::Debug for DecodedTotp {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("DecodedTotp").finish_non_exhaustive()
    }
}

/// Decode a unique TOTP configuration without retaining image data.
///
/// Dimension and pixel checks precede pixel decoding. The decoder budget is
/// `image::Limits::max_alloc`, a best-effort limit. It does not bound grayscale
/// conversion, QR processing, allocator overhead, or every decoder allocation.
pub fn decode(image_bytes: &[u8], limits: &Limits) -> Result<DecodedTotp, DecodeError> {
    if image_bytes.is_empty() {
        return Err(DecodeError::InvalidImage);
    }
    if image_bytes.len() > limits.max_bytes {
        return Err(DecodeError::TooLarge);
    }
    let format = if image_bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        image::ImageFormat::Png
    } else if image_bytes.starts_with(b"\xff\xd8\xff") {
        image::ImageFormat::Jpeg
    } else {
        return Err(DecodeError::UnsupportedFormat);
    };
    let mut image_limits = image::Limits::default();
    image_limits.max_image_width = Some(limits.max_edge_px);
    image_limits.max_image_height = Some(limits.max_edge_px);
    image_limits.max_alloc = Some(limits.max_decode_bytes);
    let reader = || {
        let mut reader = image::ImageReader::with_format(std::io::Cursor::new(image_bytes), format);
        reader.limits(image_limits.clone());
        reader
    };
    let (width, height) = reader().into_dimensions().map_err(image_error)?;
    if width > limits.max_edge_px
        || height > limits.max_edge_px
        || u64::from(width) * u64::from(height) > limits.max_pixels
    {
        return Err(DecodeError::TooLarge);
    }
    let image = to_luma8_on_white(reader().decode().map_err(image_error)?);
    let mut prepared = rqrr::PreparedImage::prepare(image);
    let grids = prepared.detect_grids();
    let mut decoded_count = 0;
    let mut candidate = None;
    for grid in &grids {
        if let Ok((_, text)) = grid.decode() {
            let text = Zeroizing::new(text);
            decoded_count += 1;
            if text.starts_with("otpauth://") {
                if candidate.is_some() {
                    return Err(DecodeError::MultipleQrCodes);
                }
                candidate = Some(text);
            }
        }
    }
    if decoded_count == 0 {
        return Err(DecodeError::NoQrFound);
    }
    let uri = candidate.ok_or(DecodeError::NotOtpAuth)?;
    if uri.starts_with("otpauth://hotp/") {
        return Err(DecodeError::UnsupportedHotp);
    }
    let (issuer, account, digits, period) =
        super::preview_metadata(&uri).ok_or(DecodeError::InvalidConfig)?;
    Ok(DecodedTotp {
        uri,
        issuer,
        account,
        digits,
        period,
    })
}

/// Probe a raw 8-bit luminance buffer for QR grid presence without decoding payloads
/// or retaining frame data.
pub fn probe_luma_qr_presence(luma: &[u8], width: u32, height: u32, row_stride: usize) -> bool {
    let limits = Limits::default();
    if width == 0 || height == 0 || width > limits.max_edge_px || height > limits.max_edge_px {
        return false;
    }
    let Some(pixels) = u64::from(width).checked_mul(u64::from(height)) else {
        return false;
    };
    if pixels == 0 || pixels > limits.max_pixels {
        return false;
    }
    let (Ok(width_usize), Ok(height_usize), Ok(pixel_count)) = (
        usize::try_from(width),
        usize::try_from(height),
        usize::try_from(pixels),
    ) else {
        return false;
    };
    if row_stride < width_usize {
        return false;
    }
    let Some(needed) = (height_usize - 1)
        .checked_mul(row_stride)
        .and_then(|prefix| prefix.checked_add(width_usize))
    else {
        return false;
    };
    if luma.len() < needed {
        return false;
    }

    let mut tight = Vec::with_capacity(pixel_count);
    for row in 0..height_usize {
        let start = row * row_stride;
        tight.extend_from_slice(&luma[start..start + width_usize]);
    }
    let Some(image) = image::GrayImage::from_raw(width, height, tight) else {
        return false;
    };
    let mut prepared = rqrr::PreparedImage::prepare(image);
    !prepared.detect_grids().is_empty()
}

fn to_luma8_on_white(image: image::DynamicImage) -> image::GrayImage {
    if !image.color().has_alpha() {
        return image.into_luma8();
    }
    let luma_alpha = image.to_luma_alpha8();
    let pixels = luma_alpha
        .pixels()
        .map(|pixel| {
            let [luma, alpha] = pixel.0.map(u16::from);
            ((luma * alpha + 255 * (255 - alpha) + 127) / 255) as u8
        })
        .collect();
    image::GrayImage::from_raw(luma_alpha.width(), luma_alpha.height(), pixels)
        .expect("pixel count matches source dimensions")
}

fn image_error(error: image::ImageError) -> DecodeError {
    match error {
        image::ImageError::Limits(_) => DecodeError::TooLarge,
        _ => DecodeError::InvalidImage,
    }
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    use image::{DynamicImage, GrayImage, ImageFormat, Luma};
    use qrcode::{Color, QrCode};

    use super::*;

    fn qr_image(text: &str) -> GrayImage {
        let qr = QrCode::new(text.as_bytes()).expect("synthetic QR fixture");
        let scale = 6;
        let quiet = 4;
        let edge = (qr.width() + quiet * 2) * scale;
        GrayImage::from_fn(edge as u32, edge as u32, |x, y| {
            let x = x as usize / scale;
            let y = y as usize / scale;
            let dark = x >= quiet
                && y >= quiet
                && x < qr.width() + quiet
                && y < qr.width() + quiet
                && qr[(x - quiet, y - quiet)] == Color::Dark;
            Luma([if dark { 0 } else { 255 }])
        })
    }

    fn encode_image(image: GrayImage, format: ImageFormat) -> Vec<u8> {
        let image = DynamicImage::ImageLuma8(image);
        let mut bytes = Cursor::new(Vec::new());
        image
            .write_to(&mut bytes, format)
            .expect("synthetic image fixture");
        bytes.into_inner()
    }

    fn qr_pair(first: &str, second: &str) -> GrayImage {
        let first = qr_image(first);
        let second = qr_image(second);
        let gap = 48;
        let mut image = GrayImage::from_pixel(
            first.width() + second.width() + gap,
            first.height().max(second.height()),
            Luma([255]),
        );
        image::imageops::replace(&mut image, &first, 0, 0);
        image::imageops::replace(&mut image, &second, i64::from(first.width() + gap), 0);
        image
    }

    fn assert_error(bytes: &[u8], limits: &Limits, expected: DecodeError, rule: &str) {
        assert!(
            matches!(decode(bytes, limits), Err(actual) if actual == expected),
            "{rule}"
        );
    }

    #[test]
    fn u_qr_02_plain_url_and_base32_are_not_configurations() {
        for text in [
            "https://example.invalid/synthetic",
            "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
        ] {
            let bytes = encode_image(qr_image(text), ImageFormat::Png);
            assert_error(
                &bytes,
                &Limits::default(),
                DecodeError::NotOtpAuth,
                "U-QR-02 explicit configuration URI required",
            );
        }
    }

    #[test]
    fn u_qr_03_unique_totp_is_selected_among_plain_codes() {
        let uri = Zeroizing::new(
            "otpauth://totp/Synthetic:account?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".to_owned(),
        );
        let plain = "https://example.invalid/synthetic";
        for (first, second) in [(plain, uri.as_str()), (uri.as_str(), plain)] {
            let bytes = encode_image(qr_pair(first, second), ImageFormat::Png);
            let decoded = decode(&bytes, &Limits::default()).expect("U-QR-03 unique TOTP");
            assert!(
                decoded.uri.as_str() == uri.as_str(),
                "U-QR-03 filter unrelated codes"
            );
            assert!(
                decoded.issuer.as_deref() == Some("Synthetic") && decoded.account == "account",
                "U-QR-03 label metadata"
            );
        }
    }

    #[test]
    fn u_qr_04_ambiguity_hotp_and_invalid_parameters_are_rejected() {
        let totp = "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";
        let hotp = "otpauth://hotp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=1";
        let invalid = "otpauth://totp/Synthetic?secret=A";
        for (first, second) in [(totp, totp), (totp, hotp), (invalid, totp)] {
            let bytes = encode_image(qr_pair(first, second), ImageFormat::Png);
            assert_error(
                &bytes,
                &Limits::default(),
                DecodeError::MultipleQrCodes,
                "U-QR-04 ambiguous configurations",
            );
        }
        let bytes = encode_image(qr_image(hotp), ImageFormat::Png);
        assert_error(
            &bytes,
            &Limits::default(),
            DecodeError::UnsupportedHotp,
            "U-QR-04 HOTP unsupported",
        );
        for suffix in [
            "&digits=7",
            "&period=0",
            "&period=301",
            "&counter=1",
            "&algorithm=SHA3",
            "&secret=AA",
            "&digits=6&digits=8",
            "&algorithm=SHA1&algorithm=SHA256",
            "&period=30&period=45",
        ] {
            let uri = Zeroizing::new(format!("{totp}{suffix}"));
            let bytes = encode_image(qr_image(&uri), ImageFormat::Png);
            assert_error(
                &bytes,
                &Limits::default(),
                DecodeError::InvalidConfig,
                "U-QR-04 original parameter bounds",
            );
        }
        for uri in [
            invalid,
            "otpauth://totp/?secret=AAAA",
            "otpauth://totp/Synthetic?secret=A%XY",
            "otpauth://unknown/Synthetic?secret=AAAA",
        ] {
            let bytes = encode_image(qr_image(uri), ImageFormat::Png);
            assert_error(
                &bytes,
                &Limits::default(),
                DecodeError::InvalidConfig,
                "U-QR-04 original URI validation",
            );
        }
    }

    #[test]
    fn u_qr_05_invalid_images_and_unsupported_formats_are_rejected() {
        assert_error(
            &[],
            &Limits::default(),
            DecodeError::InvalidImage,
            "U-QR-05 empty image",
        );
        for bytes in [
            b"\0\0\0\x18ftypheic".as_slice(),
            b"GIF89a",
            b"RIFF\0\0\0\0WEBP",
            b"<svg></svg>",
            b"otpauth://totp/Synthetic?secret=AAAA",
            b"GEZDGNBVGY3TQOJQ",
        ] {
            assert_error(
                bytes,
                &Limits::default(),
                DecodeError::UnsupportedFormat,
                "U-QR-05 PNG or JPEG magic required",
            );
        }
        for prefix in [b"\x89PNG\r\n\x1a\n".as_slice(), b"\xff\xd8\xff"] {
            assert_error(
                prefix,
                &Limits::default(),
                DecodeError::InvalidImage,
                "U-QR-05 incomplete header",
            );
            let mut disguised = prefix.to_vec();
            disguised.extend_from_slice(b"\0\0\0\x18ftypheic");
            assert_error(
                &disguised,
                &Limits::default(),
                DecodeError::InvalidImage,
                "U-QR-05 disguised unsupported payload",
            );
        }
        for format in [ImageFormat::Png, ImageFormat::Jpeg] {
            let bytes = encode_image(qr_image("synthetic"), format);
            let cut = if format == ImageFormat::Png {
                bytes.len() / 2
            } else {
                16
            };
            assert_error(
                &bytes[..cut],
                &Limits::default(),
                DecodeError::InvalidImage,
                "U-QR-05 truncated image",
            );
        }
        let blank = encode_image(
            GrayImage::from_pixel(128, 128, Luma([255])),
            ImageFormat::Png,
        );
        assert_error(
            &blank,
            &Limits::default(),
            DecodeError::NoQrFound,
            "U-QR-05 no decoded QR",
        );
    }

    #[test]
    fn u_qr_06_input_dimensions_pixels_and_decoder_budget_are_bounded() {
        let defaults = Limits::default();
        assert!(
            defaults.max_bytes == 10 * 1024 * 1024
                && defaults.max_edge_px == 4096
                && defaults.max_pixels == 16_777_216
                && defaults.max_decode_bytes == 64 * 1024 * 1024,
            "U-QR-06 default limits"
        );
        let uri = "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ";
        for format in [ImageFormat::Png, ImageFormat::Jpeg] {
            let image = qr_image(uri);
            let edge = image.width();
            let pixels = u64::from(edge) * u64::from(edge);
            let bytes = encode_image(image, format);
            for limits in [
                Limits {
                    max_bytes: bytes.len() - 1,
                    ..defaults
                },
                Limits {
                    max_edge_px: edge - 1,
                    ..defaults
                },
                Limits {
                    max_pixels: pixels - 1,
                    ..defaults
                },
                Limits {
                    max_decode_bytes: 1,
                    ..defaults
                },
            ] {
                assert_error(
                    &bytes,
                    &limits,
                    DecodeError::TooLarge,
                    "U-QR-06 explicit resource limit",
                );
            }
            let exact = Limits {
                max_bytes: bytes.len(),
                max_edge_px: edge,
                max_pixels: pixels,
                ..defaults
            };
            assert!(
                decode(&bytes, &exact).is_ok(),
                "U-QR-06 exact non-allocation limits accepted"
            );
        }
        assert_error(
            b"xx",
            &Limits {
                max_bytes: 1,
                ..defaults
            },
            DecodeError::TooLarge,
            "U-QR-06 input checked before format",
        );
        assert_error(
            &[],
            &Limits {
                max_bytes: 0,
                ..defaults
            },
            DecodeError::InvalidImage,
            "U-QR-06 empty input precedence",
        );
        for format in [ImageFormat::Png, ImageFormat::Jpeg] {
            let oversized = encode_image(GrayImage::from_pixel(4097, 1, Luma([255])), format);
            assert_error(
                &oversized,
                &defaults,
                DecodeError::TooLarge,
                "U-QR-06 default edge limit",
            );
        }
    }

    #[test]
    fn u_qr_07_algorithms_digits_periods_and_debug_preserve_rules() {
        let vectors = [
            (
                "SHA1",
                "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ",
                "94287082",
                "287082",
            ),
            (
                "SHA256",
                "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA====",
                "46119246",
                "119246",
            ),
            (
                "SHA512",
                "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNA=",
                "90693936",
                "693936",
            ),
        ];
        for (algorithm, seed, eight_digit, six_digit) in vectors {
            for (digits, expected) in [(6, six_digit), (8, eight_digit)] {
                for (period, valid_until) in [(30, 60_000), (45, 90_000)] {
                    let uri = Zeroizing::new(format!(
                        "otpauth://totp/IssuerSentinel:AccountSentinel?secret={seed}&algorithm={algorithm}&digits={digits}&period={period}"
                    ));
                    let bytes = encode_image(qr_image(&uri), ImageFormat::Png);
                    let decoded = decode(&bytes, &Limits::default())
                        .expect("U-QR-07 supported configuration");
                    assert!(
                        decoded.digits == digits && decoded.period == period,
                        "U-QR-07 original algorithm metadata"
                    );
                    assert!(
                        decoded.issuer.as_deref() == Some("IssuerSentinel")
                            && decoded.account == "AccountSentinel",
                        "U-QR-07 sentinel metadata"
                    );
                    let code = crate::totp::code_at(&decoded.uri, 59_999)
                        .expect("U-QR-07 valid RFC configuration");
                    assert!(
                        code.code.as_str() == expected && code.valid_until_ms == valid_until,
                        "U-QR-07 RFC6238 and nondefault period"
                    );
                    assert!(
                        format!("{decoded:?}") == "DecodedTotp { .. }",
                        "U-QR-07 Debug reveals no fields"
                    );
                    let alternate_debug: String = format!("{decoded:#?}")
                        .chars()
                        .filter(|character| !character.is_whitespace())
                        .collect();
                    assert!(
                        alternate_debug == "DecodedTotp{..}",
                        "U-QR-07 alternate Debug reveals no fields"
                    );
                }
            }
        }
    }

    #[test]
    fn u_qr_01_transparent_png_preserves_symbol_contrast() {
        let uri = Zeroizing::new(
            "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".to_owned(),
        );
        let symbol = qr_image(&uri);
        let rgba = image::RgbaImage::from_fn(symbol.width(), symbol.height(), |x, y| {
            if symbol.get_pixel(x, y)[0] == 0 {
                image::Rgba([0, 0, 0, 255])
            } else {
                image::Rgba([0, 0, 0, 0])
            }
        });
        let luma_alpha = image::GrayAlphaImage::from_fn(symbol.width(), symbol.height(), |x, y| {
            image::LumaA([
                0,
                if symbol.get_pixel(x, y)[0] == 0 {
                    255
                } else {
                    0
                },
            ])
        });
        for image in [
            DynamicImage::ImageRgba8(rgba),
            DynamicImage::ImageLumaA8(luma_alpha),
        ] {
            let mut bytes = Cursor::new(Vec::new());
            image
                .write_to(&mut bytes, ImageFormat::Png)
                .expect("synthetic transparent PNG fixture");
            assert!(
                decode(bytes.get_ref(), &Limits::default()).is_ok(),
                "U-QR-01 transparent PNG must retain readable contrast"
            );
        }
    }

    #[test]
    fn u_qr_01_png_and_jpeg_preserve_metadata_and_rfc6238() {
        let uri = Zeroizing::new("otpauth://totp/Label%20Issuer:synthetic%40example.invalid?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=Query%20Issuer&digits=8".to_owned());
        for format in [ImageFormat::Png, ImageFormat::Jpeg] {
            let bytes = encode_image(qr_image(&uri), format);
            let decoded = decode(&bytes, &Limits::default()).expect("U-QR-01 valid image");
            assert!(
                decoded.uri.as_str() == uri.as_str(),
                "U-QR-01 URI preservation"
            );
            assert!(
                decoded.issuer.as_deref() == Some("Query Issuer"),
                "U-QR-01 query issuer"
            );
            assert!(
                decoded.account == "synthetic@example.invalid",
                "U-QR-01 decoded account"
            );
            assert!(
                decoded.digits == 8 && decoded.period == 30,
                "U-QR-01 metadata defaults"
            );
            let code =
                crate::totp::code_at(&decoded.uri, 59_999).expect("U-QR-01 RFC configuration");
            assert!(code.code.as_str() == "94287082", "U-QR-01 RFC6238 vector");
            assert!(code.valid_until_ms == 60_000, "U-QR-01 RFC validity");
        }
    }

    #[test]
    fn probe_luma_qr_presence_detects_qr_and_rejects_blank_noise_invalid_truncated_oversize() {
        let qr = qr_image("otpauth://totp/Synthetic:probe?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ");
        let width = qr.width();
        let height = qr.height();
        let width_usize = width as usize;
        let height_usize = height as usize;

        // 1. Tight QR frame.
        assert!(probe_luma_qr_presence(
            qr.as_raw(),
            width,
            height,
            width_usize
        ));

        // 2. Padded-stride QR frame with unpadded final row (Camera2 Y-plane layout).
        let row_stride = width_usize + 24;
        let needed = (height_usize - 1) * row_stride + width_usize;
        let mut padded = vec![0xAAu8; needed];
        for row in 0..height_usize {
            let src = &qr.as_raw()[row * width_usize..(row + 1) * width_usize];
            let dst_start = row * row_stride;
            padded[dst_start..dst_start + width_usize].copy_from_slice(src);
        }
        assert!(probe_luma_qr_presence(&padded, width, height, row_stride));

        // 3. Blank frame.
        let blank = vec![0xFFu8; width_usize * height_usize];
        assert!(!probe_luma_qr_presence(&blank, width, height, width_usize));

        // 4. Deterministic pseudo-random noise frame.
        let mut seed = 0x1234_5678_9ABC_DEF0u64;
        let noise: Vec<u8> = (0..width_usize * height_usize)
            .map(|_| {
                seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
                (seed >> 56) as u8
            })
            .collect();
        assert!(!probe_luma_qr_presence(&noise, width, height, width_usize));

        // 5. Invalid positive dimensions, stride < width, and stride arithmetic overflow.
        assert!(!probe_luma_qr_presence(&blank, 0, height, width_usize));
        assert!(!probe_luma_qr_presence(&blank, width, 0, width_usize));
        assert!(!probe_luma_qr_presence(
            &blank,
            width,
            height,
            width_usize - 1
        ));
        assert!(!probe_luma_qr_presence(&blank, width, height, usize::MAX));

        // 6. Truncated tight and padded buffers.
        assert!(!probe_luma_qr_presence(
            &qr.as_raw()[..qr.as_raw().len() - 1],
            width,
            height,
            width_usize
        ));
        assert!(!probe_luma_qr_presence(
            &padded[..needed - 1],
            width,
            height,
            row_stride
        ));
        assert!(!probe_luma_qr_presence(&[], 1, 1, 1));

        // 7. Oversized dimensions (> 4096 edge or > 16_777_216 pixels).
        let row_4097 = vec![0xFFu8; 4097];
        assert!(!probe_luma_qr_presence(&row_4097, 4097, 1, 4097));
        assert!(!probe_luma_qr_presence(&row_4097, 1, 4097, 1));
    }
}
