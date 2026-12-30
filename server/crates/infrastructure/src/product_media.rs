//! Bounded server-side preparation of private product images. Storage and
//! authorization are separate adapters; this function makes no network calls.
use image::{
    DynamicImage, ImageFormat, ImageReader, Limits, Rgb, RgbImage, codecs::jpeg::JpegEncoder,
};
use std::io::Cursor;

pub const MAX_PRODUCT_IMAGE_BYTES: usize = 8 * 1024 * 1024;
pub const MAX_IMAGE_EDGE: u32 = 4096;
pub const MAX_IMAGE_PIXELS: u64 = 12_000_000;
pub const THUMBNAIL_EDGE: u32 = 512;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProductImageError {
    Invalid,
    Unsupported,
    Limit,
}

pub struct PreparedProductImage {
    pub original_sha256: [u8; 32],
    pub original_mime: &'static str,
    pub width: u32,
    pub height: u32,
    pub thumbnail_width: u32,
    pub thumbnail_height: u32,
    pub thumbnail_jpeg: Vec<u8>,
}

pub fn prepare_product_image(bytes: &[u8]) -> Result<PreparedProductImage, ProductImageError> {
    if bytes.is_empty() {
        return Err(ProductImageError::Invalid);
    }
    if bytes.len() > MAX_PRODUCT_IMAGE_BYTES {
        return Err(ProductImageError::Limit);
    }
    let format = image::guess_format(bytes).map_err(|_| ProductImageError::Unsupported)?;
    let original_mime = match format {
        ImageFormat::Jpeg => "image/jpeg",
        ImageFormat::Png => "image/png",
        _ => return Err(ProductImageError::Unsupported),
    };
    let (width, height) = ImageReader::with_format(Cursor::new(bytes), format)
        .into_dimensions()
        .map_err(|_| ProductImageError::Invalid)?;
    if width == 0
        || height == 0
        || width > MAX_IMAGE_EDGE
        || height > MAX_IMAGE_EDGE
        || u64::from(width) * u64::from(height) > MAX_IMAGE_PIXELS
    {
        return Err(ProductImageError::Limit);
    }
    let mut reader = ImageReader::with_format(Cursor::new(bytes), format);
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_IMAGE_EDGE);
    limits.max_image_height = Some(MAX_IMAGE_EDGE);
    limits.max_alloc = Some(96 * 1024 * 1024);
    reader.limits(limits);
    let decoded = reader.decode().map_err(|error| match error {
        image::ImageError::Limits(_) => ProductImageError::Limit,
        _ => ProductImageError::Invalid,
    })?;
    let thumbnail = decoded.thumbnail(THUMBNAIL_EDGE, THUMBNAIL_EDGE).to_rgba8();
    // JPEG has no alpha. Composite transparent menu images over a neutral white
    // background rather than exposing undefined RGB values under transparency.
    let rgb = RgbImage::from_fn(thumbnail.width(), thumbnail.height(), |x, y| {
        let p = thumbnail.get_pixel(x, y).0;
        let a = u16::from(p[3]);
        Rgb([0, 1, 2].map(|i| (((u16::from(p[i]) * a + 255 * (255 - a)) + 127) / 255) as u8))
    });
    let mut thumbnail_jpeg = Vec::new();
    JpegEncoder::new_with_quality(&mut thumbnail_jpeg, 82)
        .encode_image(&DynamicImage::ImageRgb8(rgb))
        .map_err(|_| ProductImageError::Invalid)?;
    Ok(PreparedProductImage {
        original_sha256: <sha2::Sha256 as sha2::Digest>::digest(bytes).into(),
        original_mime,
        width,
        height,
        thumbnail_width: thumbnail.width(),
        thumbnail_height: thumbnail.height(),
        thumbnail_jpeg,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{Rgba, RgbaImage};

    fn png(width: u32, height: u32) -> Vec<u8> {
        let mut cursor = Cursor::new(Vec::new());
        DynamicImage::ImageRgba8(RgbaImage::from_pixel(width, height, Rgba([0, 0, 0, 0])))
            .write_to(&mut cursor, ImageFormat::Png)
            .unwrap();
        cursor.into_inner()
    }

    #[test]
    fn prepares_real_png_and_jpeg_thumbnail_with_bounds_and_stripped_alpha() {
        let p = prepare_product_image(&png(800, 400)).unwrap();
        assert_eq!(p.original_mime, "image/png");
        assert_eq!((p.width, p.height), (800, 400));
        assert_eq!((p.thumbnail_width, p.thumbnail_height), (512, 256));
        assert_eq!(
            image::guess_format(&p.thumbnail_jpeg).unwrap(),
            ImageFormat::Jpeg
        );
        let jpeg = image::load_from_memory(&p.thumbnail_jpeg)
            .unwrap()
            .to_rgb8();
        assert!(jpeg.get_pixel(0, 0).0.iter().all(|v| *v >= 250));
        let q = prepare_product_image(&p.thumbnail_jpeg).unwrap();
        assert_eq!(q.original_mime, "image/jpeg");
        assert_eq!((q.thumbnail_width, q.thumbnail_height), (512, 256));
    }

    #[test]
    fn rejects_untrusted_formats_and_oversized_dimensions_or_bytes() {
        assert_eq!(
            prepare_product_image(b"not an image").err(),
            Some(ProductImageError::Unsupported)
        );
        assert_eq!(
            prepare_product_image(&[]).err(),
            Some(ProductImageError::Invalid)
        );
        assert_eq!(
            prepare_product_image(&vec![0; MAX_PRODUCT_IMAGE_BYTES + 1]).err(),
            Some(ProductImageError::Limit)
        );
        assert_eq!(
            prepare_product_image(&png(MAX_IMAGE_EDGE + 1, 1)).err(),
            Some(ProductImageError::Limit)
        );
    }
}
