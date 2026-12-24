use crate::Settings;
use anyhow::{anyhow, Result};
use std::io::Cursor;
use std::num::NonZeroU64;
use std::path::Path;

struct Rgba {
    pixels: Vec<u8>,
    width: u32,
    height: u32,
}

fn is_animated(data: &[u8]) -> bool {
    data.windows(4).any(|w| w == b"acTL")
}

fn decode_png(data: &[u8]) -> Result<Rgba> {
    let mut decoder = png::Decoder::new(Cursor::new(data));
    decoder.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16 | png::Transformations::ALPHA);
    let mut reader = decoder.read_info()?;
    let size = reader.output_buffer_size().ok_or_else(|| anyhow!("image is too large"))?;
    let mut buffer = vec![0; size];
    let info = reader.next_frame(&mut buffer)?;
    buffer.truncate(info.buffer_size());
    let pixels = match info.color_type {
        png::ColorType::Rgba => buffer,
        png::ColorType::GrayscaleAlpha => buffer.chunks_exact(2).flat_map(|c| [c[0], c[0], c[0], c[1]]).collect(),
        png::ColorType::Rgb => buffer.chunks_exact(3).flat_map(|c| [c[0], c[1], c[2], 255]).collect(),
        png::ColorType::Grayscale => buffer.iter().flat_map(|&g| [g, g, g, 255]).collect(),
        png::ColorType::Indexed => return Err(anyhow!("unexpanded palette")),
    };
    Ok(Rgba { pixels, width: info.width, height: info.height })
}

fn oxipng_options(settings: &Settings, allow_zopfli: bool) -> oxipng::Options {
    let mut options = oxipng::Options::from_preset(settings.args.level);
    options.strip = oxipng::StripChunks::Safe;
    options.optimize_alpha = true;
    if allow_zopfli && settings.args.zopfli {
        options.deflater = oxipng::Deflater::Zopfli(oxipng::ZopfliOptions {
            iteration_count: NonZeroU64::new(15).unwrap(),
            ..Default::default()
        });
    }
    options
}

fn quality_range(text: &str) -> (u8, u8) {
    let (low, high) = text.split_once('-').unwrap_or(("0", text));
    let low = low.trim().parse().unwrap_or(0u8).min(100);
    let high = high.trim().parse().unwrap_or(100u8).min(100).max(low);
    (low, high)
}

fn psnr(original: &[u8], palette: &[imagequant::RGBA], indices: &[u8]) -> f64 {
    let mut error = 0f64;
    for (pixel, &index) in original.chunks_exact(4).zip(indices) {
        let mapped = palette[index as usize];
        let a0 = pixel[3] as f64 / 255.0;
        let a1 = mapped.a as f64 / 255.0;
        let channels = [
            (pixel[0] as f64 * a0, mapped.r as f64 * a1),
            (pixel[1] as f64 * a0, mapped.g as f64 * a1),
            (pixel[2] as f64 * a0, mapped.b as f64 * a1),
            (pixel[3] as f64, mapped.a as f64),
        ];
        for (x, y) in channels {
            error += (x - y) * (x - y);
        }
    }
    let samples = (indices.len() * 4).max(1) as f64;
    let mse = error / samples;
    if mse <= 0.0 { f64::INFINITY } else { 10.0 * (255.0f64 * 255.0 / mse).log10() }
}

fn quantize(image: &Rgba, settings: &Settings) -> Result<Option<Vec<u8>>> {
    let (low, high) = quality_range(&settings.args.png_quality);
    let mut attributes = imagequant::Attributes::new();
    attributes.set_speed(settings.args.png_speed)?;
    attributes.set_quality(low, high)?;
    let pixels: Vec<imagequant::RGBA> =
        image.pixels.chunks_exact(4).map(|c| imagequant::RGBA::new(c[0], c[1], c[2], c[3])).collect();
    let mut source = attributes.new_image(pixels, image.width as usize, image.height as usize, 0.0)?;
    let mut result = match attributes.quantize(&mut source) {
        Ok(result) => result,
        Err(imagequant::Error::QualityTooLow) => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    result.set_dithering_level(settings.args.png_dither.clamp(0.0, 1.0))?;
    let (palette, indices) = result.remapped(&mut source)?;
    if result.remapping_quality().is_some_and(|quality| quality < low) {
        return Ok(None);
    }
    if psnr(&image.pixels, &palette, &indices) < settings.args.png_min_psnr {
        return Ok(None);
    }

    let rgb: Vec<u8> = palette.iter().flat_map(|c| [c.r, c.g, c.b]).collect();
    let mut alpha: Vec<u8> = palette.iter().map(|c| c.a).collect();
    while alpha.last() == Some(&255) {
        alpha.pop();
    }

    let mut encoded = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut encoded, image.width, image.height);
        encoder.set_color(png::ColorType::Indexed);
        encoder.set_depth(png::BitDepth::Eight);
        encoder.set_palette(rgb);
        if !alpha.is_empty() {
            encoder.set_trns(alpha);
        }
        encoder.set_compression(png::Compression::Fast);
        let mut writer = encoder.write_header()?;
        writer.write_image_data(&indices)?;
        writer.finish()?;
    }
    Ok(Some(oxipng::optimize_from_memory(&encoded, &oxipng_options(settings, false)).unwrap_or(encoded)))
}

const IHDR_END: usize = 33;
const SIZE_CHUNK: &[u8; 4] = b"fnSz";

pub fn has_logical_size(data: &[u8]) -> bool {
    data.len() > IHDR_END + 20 && data.starts_with(b"\x89PNG") && &data[IHDR_END + 4..IHDR_END + 8] == SIZE_CHUNK
}

fn insert_logical_size(data: &[u8], width: u32, height: u32) -> Vec<u8> {
    let mut body = SIZE_CHUNK.to_vec();
    body.extend_from_slice(&width.to_be_bytes());
    body.extend_from_slice(&height.to_be_bytes());
    let mut output = Vec::with_capacity(data.len() + 20);
    output.extend_from_slice(&data[..IHDR_END]);
    output.extend_from_slice(&8u32.to_be_bytes());
    output.extend_from_slice(&body);
    output.extend_from_slice(&crc32fast::hash(&body).to_be_bytes());
    output.extend_from_slice(&data[IHDR_END..]);
    output
}

fn is_pixel_art(image: &Rgba) -> bool {
    let mut empty = 0u64;
    let mut soft = 0u64;
    let mut solid = 0u64;
    for pixel in image.pixels.chunks_exact(4) {
        match pixel[3] {
            0 => empty += 1,
            255 => solid += 1,
            _ => soft += 1,
        }
    }
    empty * 100 > solid + soft && soft * 1000 < solid + soft
}

fn target_size(image: &Rgba, path: &Path, settings: &Settings) -> Option<(u32, u32)> {
    let limit = settings.texture_limit(path);
    if limit == 0 {
        return None;
    }
    let pixels = image.width as u64 * image.height as u64;
    let side = image.width.max(image.height);
    if side <= settings.args.max_texture_side && (pixels <= limit || is_pixel_art(image)) {
        return None;
    }
    let by_area = (limit as f64 / pixels as f64).sqrt();
    let by_side = settings.args.max_texture_side as f64 / side as f64;
    let scale = by_area.min(by_side).min(1.0);
    let apply = |value: u32| ((value as f64 * scale).floor() as u32).max(1);
    Some((apply(image.width), apply(image.height)))
}

fn resize(image: &Rgba, width: u32, height: u32) -> Result<Rgba> {
    use fast_image_resize as fir;
    let source = fir::images::ImageRef::new(image.width, image.height, &image.pixels, fir::PixelType::U8x4)?;
    let mut target = fir::images::Image::new(width, height, fir::PixelType::U8x4);
    let options = fir::ResizeOptions::new().resize_alg(fir::ResizeAlg::Convolution(fir::FilterType::CatmullRom)).use_alpha(true);
    fir::Resizer::new().resize(&source, &mut target, &options)?;
    Ok(Rgba { pixels: target.into_vec(), width, height })
}

fn bit_depth(data: &[u8]) -> u8 {
    if data.len() > 24 && &data[12..16] == b"IHDR" { data[24] } else { 8 }
}

fn encode_rgba(image: &Rgba) -> Result<Vec<u8>> {
    let mut encoded = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut encoded, image.width, image.height);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        encoder.set_compression(png::Compression::Fast);
        let mut writer = encoder.write_header()?;
        writer.write_image_data(&image.pixels)?;
        writer.finish()?;
    }
    Ok(encoded)
}

fn lossless(data: &[u8], settings: &Settings) -> Result<Option<Vec<u8>>> {
    match oxipng::optimize_from_memory(data, &oxipng_options(settings, true)) {
        Ok(optimized) if optimized.len() < data.len() => Ok(Some(optimized)),
        Ok(_) => Ok(None),
        Err(error) => Err(anyhow!("{error}")),
    }
}

pub fn optimize_png(path: &Path, data: &[u8], settings: &Settings) -> Result<Option<Vec<u8>>> {
    if has_logical_size(data) {
        return Ok(None);
    }
    let animated = is_animated(data);
    if !settings.lossy_for(path) || animated {
        return lossless(data, settings);
    }
    let image = decode_png(data)?;
    if let Some((width, height)) = target_size(&image, path, settings) {
        let resized = resize(&image, width, height)?;
        let encoded = match quantize(&resized, settings)? {
            Some(quantized) => quantized,
            None => {
                let raw = encode_rgba(&resized)?;
                oxipng::optimize_from_memory(&raw, &oxipng_options(settings, true)).unwrap_or(raw)
            }
        };
        return Ok(Some(insert_logical_size(&encoded, image.width, image.height)));
    }
    if data.len() >= settings.args.png_quantize_min_bytes {
        if let Some(quantized) = quantize(&image, settings)? {
            if settings.worth(data.len(), quantized.len()) {
                return Ok(Some(quantized));
            }
        }
    }
    if bit_depth(data) == 16 {
        let reduced = encode_rgba(&image)?;
        let reduced = oxipng::optimize_from_memory(&reduced, &oxipng_options(settings, true)).unwrap_or(reduced);
        if reduced.len() < data.len() {
            return Ok(Some(reduced));
        }
    }
    lossless(data, settings)
}

fn jpegtran(settings: &Settings, data: &[u8]) -> Option<Vec<u8>> {
    let tool = settings.tools.jpegtran.as_ref()?;
    let output = crate::media::pipe(tool, &["-copy", "none", "-optimize", "-progressive"], data).ok()?;
    if output.is_empty() { None } else { Some(output) }
}

pub fn optimize_jpg(path: &Path, data: &[u8], settings: &Settings) -> Result<Option<Vec<u8>>> {
    let mut best: Option<Vec<u8>> = jpegtran(settings, data).filter(|out| out.len() < data.len());
    if settings.lossy_for(path) {
        let mut decoder = jpeg_decoder::Decoder::new(Cursor::new(data));
        let pixels = decoder.decode()?;
        let info = decoder.info().ok_or_else(|| anyhow!("missing JPEG info"))?;
        let color = match info.pixel_format {
            jpeg_decoder::PixelFormat::L8 => Some(jpeg_encoder::ColorType::Luma),
            jpeg_decoder::PixelFormat::RGB24 => Some(jpeg_encoder::ColorType::Rgb),
            _ => None,
        };
        if let Some(color) = color {
            let mut encoded = Vec::new();
            let mut encoder = jpeg_encoder::Encoder::new(&mut encoded, settings.args.jpg_quality.clamp(1, 100));
            encoder.set_progressive(true);
            encoder.set_optimized_huffman_tables(true);
            encoder.set_sampling_factor(jpeg_encoder::SamplingFactor::F_2_2);
            encoder.encode(&pixels, info.width, info.height, color)?;
            let encoded = jpegtran(settings, &encoded).filter(|out| out.len() < encoded.len()).unwrap_or(encoded);
            let current = best.as_ref().map(|b| b.len()).unwrap_or(data.len());
            if settings.worth(data.len(), encoded.len()) && encoded.len() < current {
                best = Some(encoded);
            }
        }
    }
    Ok(best)
}
