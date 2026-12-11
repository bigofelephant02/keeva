use flate2::read::GzDecoder;
#[cfg(feature = "save_kdbx4")]
use flate2::write::GzEncoder;
#[cfg(feature = "save_kdbx4")]
use flate2::Compression as Flate2Compression;
use std::io::Read;
#[cfg(feature = "save_kdbx4")]
use std::io::Write;
use zeroize::Zeroizing;

pub trait Compression {
    #[cfg(feature = "save_kdbx4")]
    fn compress(&self, in_buffer: &[u8]) -> Result<Zeroizing<Vec<u8>>, std::io::Error>;
    #[cfg(feature = "save_kdbx4")]
    fn compress_limited(&self, in_buffer: &[u8], max_bytes: usize) -> Result<Zeroizing<Vec<u8>>, std::io::Error>;
    fn decompress(&self, in_buffer: &[u8]) -> Result<Zeroizing<Vec<u8>>, std::io::Error>;
    fn decompress_limited(&self, in_buffer: &[u8], max_bytes: usize) -> Result<Zeroizing<Vec<u8>>, std::io::Error>;
}

pub struct NoCompression;

impl Compression for NoCompression {
    #[cfg(feature = "save_kdbx4")]
    fn compress_limited(&self, in_buffer: &[u8], max_bytes: usize) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        let mut result = LimitedBuffer::new(max_bytes);
        result.write_all(in_buffer)?;
        Ok(result.into_zeroizing())
    }
    fn decompress_limited(&self, in_buffer: &[u8], max_bytes: usize) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        if in_buffer.len() > max_bytes {
            return Err(std::io::ErrorKind::FileTooLarge.into());
        }
        Ok(Zeroizing::new(in_buffer.to_vec()))
    }
    #[cfg(feature = "save_kdbx4")]
    fn compress(&self, in_buffer: &[u8]) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        Ok(Zeroizing::new(in_buffer.to_vec()))
    }
    fn decompress(&self, in_buffer: &[u8]) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        Ok(Zeroizing::new(in_buffer.to_vec()))
    }
}

pub struct GZipCompression;

impl Compression for GZipCompression {
    #[cfg(feature = "save_kdbx4")]
    fn compress_limited(&self, in_buffer: &[u8], max_bytes: usize) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        let result = LimitedBuffer::new(max_bytes);
        let mut encoder = GzEncoder::new(result, Flate2Compression::default());
        encoder.write_all(in_buffer)?;
        Ok(encoder.finish()?.into_zeroizing())
    }
    fn decompress_limited(&self, in_buffer: &[u8], max_bytes: usize) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        let mut decoder = GzDecoder::new(in_buffer);
        let mut result = Zeroizing::new(Vec::new());
        let mut chunk = Zeroizing::new([0u8; 8192]);
        loop {
            // Read at most one byte beyond the budget; never append that sentinel.
            let remaining = max_bytes.saturating_sub(result.len());
            let count = chunk.len().min(remaining.saturating_add(1));
            let Some(buf) = chunk.get_mut(..count) else {
                return Err(std::io::ErrorKind::InvalidInput.into());
            };
            let read = decoder.read(buf)?;
            if read == 0 {
                return Ok(result);
            }
            if read > remaining {
                return Err(std::io::ErrorKind::FileTooLarge.into());
            }
            let Some(slice) = chunk.get(..read) else {
                return Err(std::io::ErrorKind::InvalidInput.into());
            };
            result.extend_from_slice(slice);
        }
    }
    #[cfg(feature = "save_kdbx4")]
    fn compress(&self, in_buffer: &[u8]) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        let mut res = Zeroizing::new(Vec::new());
        let mut encoder = GzEncoder::new(&mut *res, Flate2Compression::default());
        encoder.write_all(in_buffer)?;
        encoder.flush()?;
        encoder.finish()?;
        Ok(res)
    }
    fn decompress(&self, in_buffer: &[u8]) -> Result<Zeroizing<Vec<u8>>, std::io::Error> {
        let mut res = Zeroizing::new(Vec::new());
        let mut decoder = GzDecoder::new(in_buffer);
        decoder.read_to_end(&mut res)?;
        Ok(res)
    }
}

/// Internal bounded byte sink for opt-in saving. A failed append leaves existing
/// bytes intact. Geometric growth is capped before allocation, including capacity.
#[cfg(feature = "save_kdbx4")]
pub(crate) struct LimitedBuffer {
    bytes: Zeroizing<Vec<u8>>,
    limit: usize,
    pub(crate) limit_hit: bool,
}
#[cfg(feature = "save_kdbx4")]
impl LimitedBuffer {
    pub(crate) fn new(limit: usize) -> Self {
        Self { bytes: Zeroizing::new(Vec::new()), limit, limit_hit: false }
    }
    pub(crate) fn into_zeroizing(self) -> Zeroizing<Vec<u8>> { self.bytes }
}
#[cfg(feature = "save_kdbx4")]
impl Write for LimitedBuffer {
    fn write(&mut self, input: &[u8]) -> std::io::Result<usize> {
        if input.len() > self.limit.saturating_sub(self.bytes.len()) {
            self.limit_hit = true;
            return Err(std::io::ErrorKind::FileTooLarge.into());
        }
        let required = self.bytes.len() + input.len();
        if required > self.bytes.capacity() {
            let target = required.max(self.bytes.capacity().saturating_mul(2)).max(4096).min(self.limit);
            let additional = target - self.bytes.len();
            if self.bytes.try_reserve_exact(additional).is_err()
                || self.bytes.capacity() > self.limit {
                self.limit_hit = true;
                return Err(std::io::ErrorKind::FileTooLarge.into());
            }
        }
        self.bytes.extend_from_slice(input);
        Ok(input.len())
    }
    fn flush(&mut self) -> std::io::Result<()> { Ok(()) }
}
#[cfg(feature = "save_kdbx4")]
impl std::fmt::Write for LimitedBuffer {
    fn write_str(&mut self, text: &str) -> std::fmt::Result {
        self.write_all(text.as_bytes()).map_err(|_| std::fmt::Error)
    }
}

#[cfg(all(test, feature = "save_kdbx4"))]
mod keeplune_tests {
    use super::*;

    #[test]
    fn keeplune_save_sink_bounds_capacity_and_preserves_prefix_on_refusal() {
        let mut buffer = LimitedBuffer::new(5000);
        for _ in 0..5000 { buffer.write_all(&[7]).unwrap(); }
        assert!(buffer.bytes.capacity() <= 5000);
        assert_eq!(buffer.write_all(&[8]).unwrap_err().kind(), std::io::ErrorKind::FileTooLarge);
        assert_eq!(&*buffer.bytes, &vec![7; 5000]);
        let mut utf8 = LimitedBuffer::new(3);
        std::fmt::Write::write_str(&mut utf8, "中").unwrap();
        assert!(std::fmt::Write::write_str(&mut utf8, "文").is_err());
        assert_eq!(&*utf8.into_zeroizing(), "中".as_bytes());
        let mut zero = LimitedBuffer::new(0);
        zero.write_all(&[]).unwrap();
        assert!(zero.write_all(&[1]).is_err());
        assert_eq!(zero.bytes.capacity(), 0);
    }

    #[test]
    fn keeplune_save_compression_limits_include_gzip_finish_and_raw_copy() {
        // Synthetic incompressible input; not a credential or cryptographic RNG.
        let mut state = 7u32;
        let source: Vec<u8> = (0..32768).map(|_| {
            state ^= state << 13; state ^= state >> 17; state ^= state << 5;
            state as u8
        }).collect();
        let compressed: zeroize::Zeroizing<Vec<u8>> = GZipCompression.compress_limited(&source, source.len() + 1024).unwrap();
        assert_eq!(&*GZipCompression.decompress(&compressed).unwrap(), &source);
        let exact = GZipCompression.compress_limited(&source, compressed.len()).unwrap();
        assert_eq!(exact, compressed);
        assert!(exact.capacity() <= compressed.len());
        for limit in [0, 1, compressed.len() - 1] {
            assert_eq!(GZipCompression.compress_limited(&source, limit).unwrap_err().kind(), std::io::ErrorKind::FileTooLarge);
        }
        assert_eq!(&*NoCompression.compress_limited(&source, source.len()).unwrap(), &source);
        assert!(NoCompression.compress_limited(&source, source.len() - 1).is_err());
    }

    #[test]
    fn keeplune_gzip_boundaries_and_corruption() {
        let source = vec![0u8; 1024 * 1024];
        let encoded = GZipCompression.compress(&source).unwrap();
        assert!(encoded.len() < 4096);
        assert_eq!(GZipCompression.decompress_limited(&encoded, source.len()).unwrap().len(), source.len());
        for limit in [0, 1, source.len() - 1] {
            let error = GZipCompression.decompress_limited(&encoded, limit).unwrap_err();
            assert_eq!(error.kind(), std::io::ErrorKind::FileTooLarge);
        }
        let mut corrupt = (*encoded).clone();
        let length = corrupt.len();
        corrupt[length - 8] ^= 1; // CRC, not a payload budget failure.
        assert!(GZipCompression.decompress_limited(&corrupt, source.len() + 1).is_err());
        assert!(NoCompression.decompress_limited(&source, source.len() - 1).is_err());
    }
}
