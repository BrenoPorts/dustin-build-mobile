use crate::Settings;
use anyhow::{anyhow, Result};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

pub struct Tools {
    pub ffmpeg: Option<PathBuf>,
    pub ffprobe: Option<PathBuf>,
    pub jpegtran: Option<PathBuf>,
}

fn which(name: &str) -> Option<PathBuf> {
    let path = std::env::var_os("PATH")?;
    let extensions: Vec<String> = if cfg!(windows) {
        vec![".exe".into(), String::new()]
    } else {
        vec![String::new()]
    };
    for dir in std::env::split_paths(&path) {
        for extension in &extensions {
            let candidate = dir.join(format!("{name}{extension}"));
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

impl Tools {
    pub fn detect() -> Tools {
        Tools { ffmpeg: which("ffmpeg"), ffprobe: which("ffprobe"), jpegtran: which("jpegtran") }
    }
}

pub fn pipe(tool: &Path, args: &[&str], input: &[u8]) -> Result<Vec<u8>> {
    let mut child = Command::new(tool)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()?;
    let mut stdin = child.stdin.take().ok_or_else(|| anyhow!("no stdin"))?;
    let input = input.to_vec();
    let writer = std::thread::spawn(move || {
        let _ = stdin.write_all(&input);
    });
    let mut output = Vec::new();
    child.stdout.take().ok_or_else(|| anyhow!("no stdout"))?.read_to_end(&mut output)?;
    let status = child.wait()?;
    let _ = writer.join();
    if !status.success() {
        return Err(anyhow!("{} failed", tool.display()));
    }
    Ok(output)
}

fn run(tool: &Path, args: &[String]) -> Result<Vec<u8>> {
    let output = Command::new(tool).args(args).stdin(Stdio::null()).stderr(Stdio::null()).output()?;
    if !output.status.success() {
        return Err(anyhow!("{} failed", tool.display()));
    }
    Ok(output.stdout)
}

struct Probe {
    bitrate: u64,
    channels: u32,
}

fn probe_audio(settings: &Settings, path: &Path) -> Option<Probe> {
    let tool = settings.tools.ffprobe.as_ref()?;
    let args = [
        "-v".to_string(),
        "error".into(),
        "-select_streams".into(),
        "a:0".into(),
        "-show_entries".into(),
        "format=bit_rate:stream=bit_rate,channels".into(),
        "-of".into(),
        "json".into(),
        path.to_string_lossy().to_string(),
    ];
    let output = run(tool, &args).ok()?;
    let json: serde_json::Value = serde_json::from_slice(&output).ok()?;
    let number = |value: &serde_json::Value| -> u64 {
        match value {
            serde_json::Value::String(s) => s.parse().unwrap_or(0),
            serde_json::Value::Number(n) => n.to_string().parse().unwrap_or(0),
            _ => 0,
        }
    };
    let stream = json.get("streams").and_then(|s| s.get(0));
    let mut bitrate = stream.and_then(|s| s.get("bit_rate")).map(number).unwrap_or(0);
    if bitrate == 0 {
        bitrate = json.get("format").and_then(|f| f.get("bit_rate")).map(number).unwrap_or(0);
    }
    let channels = stream.and_then(|s| s.get("channels")).map(number).unwrap_or(0) as u32;
    Some(Probe { bitrate, channels })
}

fn channels_identical(settings: &Settings, path: &Path) -> bool {
    let Some(ffmpeg) = settings.tools.ffmpeg.as_ref() else { return false };
    let args = [
        "-v".to_string(),
        "error".into(),
        "-nostdin".into(),
        "-i".into(),
        path.to_string_lossy().to_string(),
        "-map".into(),
        "0:a:0".into(),
        "-f".into(),
        "s16le".into(),
        "-acodec".into(),
        "pcm_s16le".into(),
        "-ac".into(),
        "2".into(),
        "-".into(),
    ];
    let Ok(raw) = run(ffmpeg, &args) else { return false };
    if raw.len() < 4 {
        return false;
    }
    raw.chunks_exact(4).all(|frame| {
        let left = i16::from_le_bytes([frame[0], frame[1]]) as i32;
        let right = i16::from_le_bytes([frame[2], frame[3]]) as i32;
        (left - right).abs() <= 2
    })
}

fn encode(settings: &Settings, path: &Path, extension: &str, args: Vec<String>) -> Result<Option<Vec<u8>>> {
    let ffmpeg = settings.tools.ffmpeg.as_ref().ok_or_else(|| anyhow!("ffmpeg is missing"))?;
    let temp = std::env::temp_dir().join(format!(
        "funkin-optimizer-{}-{}.{}",
        std::process::id(),
        blake3::hash(path.to_string_lossy().as_bytes()).to_hex(),
        extension
    ));
    let mut full = vec!["-v".to_string(), "error".into(), "-nostdin".into(), "-y".into(), "-i".into(), path.to_string_lossy().to_string()];
    full.extend(args);
    full.push(temp.to_string_lossy().to_string());
    let result = run(ffmpeg, &full).map(|_| std::fs::read(&temp).ok());
    let _ = std::fs::remove_file(&temp);
    Ok(result?.filter(|data| !data.is_empty()))
}

pub fn ogg_quality(settings: &Settings, path: &Path) -> f32 {
    let name = path.file_name().map(|n| n.to_string_lossy().to_lowercase()).unwrap_or_default();
    match settings.args.ogg_voice_quality {
        Some(quality) if name.contains("voice") => quality,
        _ => settings.args.ogg_quality,
    }
}

pub fn optimize_ogg(path: &Path, data: &[u8], settings: &Settings) -> Result<Option<Vec<u8>>> {
    if !settings.lossy_for(path) {
        return Ok(None);
    }
    let probe = probe_audio(settings, path).unwrap_or(Probe { bitrate: 0, channels: 0 });
    let mono = !settings.args.no_mono && probe.channels == 2 && channels_identical(settings, path);
    if !mono && probe.bitrate > 0 && probe.bitrate <= settings.args.ogg_skip_bitrate {
        return Ok(None);
    }
    let mut args = vec![
        "-map".to_string(),
        "0:a:0".into(),
        "-c:a".into(),
        "libvorbis".into(),
        "-q:a".into(),
        format!("{}", ogg_quality(settings, path)),
        "-map_metadata".into(),
        "-1".into(),
    ];
    if mono {
        args.extend(["-ac".to_string(), "1".into()]);
    }
    let encoded = encode(settings, path, "ogg", args)?;
    Ok(encoded.filter(|out| settings.worth(data.len(), out.len())))
}

pub fn optimize_video(path: &Path, data: &[u8], settings: &Settings) -> Result<Option<Vec<u8>>> {
    if !settings.lossy_for(path) {
        return Ok(None);
    }
    let extension = path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_else(|| "mp4".into());
    let a = &settings.args;
    let mut args = vec![
        "-map".to_string(),
        "0:v:0".into(),
        "-map".into(),
        "0:a?".into(),
        "-c:v".into(),
        "libx264".into(),
        "-preset".into(),
        a.video_preset.clone(),
        "-crf".into(),
        a.video_crf.to_string(),
        "-pix_fmt".into(),
        "yuv420p".into(),
        "-profile:v".into(),
        "high".into(),
        "-vf".into(),
        format!("scale=-2:'min({},ih)':flags=lanczos", a.video_height),
        "-c:a".into(),
        "aac".into(),
        "-b:a".into(),
        a.video_audio_bitrate.clone(),
        "-map_metadata".into(),
        "-1".into(),
    ];
    if a.video_fps_max > 0 {
        args.extend(["-fpsmax".to_string(), a.video_fps_max.to_string()]);
    }
    if extension == "mp4" || extension == "mov" {
        args.extend(["-movflags".to_string(), "+faststart".into()]);
    }
    let encoded = encode(settings, path, &extension, args)?;
    Ok(encoded.filter(|out| settings.worth(data.len(), out.len())))
}
