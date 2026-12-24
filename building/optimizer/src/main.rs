mod image;
mod media;
mod store;
mod text;

use anyhow::Result;
use clap::Parser;
use globset::{Glob, GlobSet, GlobSetBuilder};
use rayon::prelude::*;
use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;
use std::time::Instant;

const SKIP_DIRS: &[&str] = &[".git", ".haxelib", "export", "node_modules", ".optimizer-store"];
const JUNK_FILES: &[&str] = &[".ds_store", "thumbs.db", "desktop.ini"];
const JUNK_EXTENSIONS: &[&str] = &[
    "psd", "fla", "xfl", "ase", "aseprite", "kra", "xcf", "sai", "blend", "blend1", "flp", "mmpz", "bak", "tmp", "orig",
];
const DEFAULT_KEEP: &[&str] = &["*lut*", "*mask*", "*gradient*", "*palette*", "*noise*", "*dither*"];

#[derive(Parser, Clone)]
#[command(name = "funkin-optimizer", version, about = "Fast asset optimizer for PNG, JPG, JSON, XML, shaders, OGG and video files")]
pub struct Args {
    #[arg(default_values_t = vec!["assets".to_string(), "mods".to_string()])]
    pub paths: Vec<String>,
    #[arg(long, help = "Allow visually lossless re-encoding of PNG, JPG, OGG and video files")]
    pub lossy: bool,
    #[arg(long, help = "Glob of files that must never be re-encoded lossily (repeatable)")]
    pub keep: Vec<String>,
    #[arg(long, help = "Do not protect masks, LUTs, gradients and palettes from lossy encoding")]
    pub no_default_keep: bool,
    #[arg(long, default_value_t = 3, value_parser = clap::value_parser!(u8).range(0..=6), help = "oxipng level (0-6)")]
    pub level: u8,
    #[arg(long, help = "Use zopfli for lossless PNG files (much slower)")]
    pub zopfli: bool,
    #[arg(long, default_value = "85-100", help = "Quantization quality range for PNG files with --lossy")]
    pub png_quality: String,
    #[arg(long, default_value_t = 3, value_parser = clap::value_parser!(i32).range(1..=10), help = "Quantization speed (1 = best, 10 = fastest)")]
    pub png_speed: i32,
    #[arg(long, default_value_t = 1.0, help = "Dithering level for quantized PNG files (0-1)")]
    pub png_dither: f32,
    #[arg(long, default_value_t = 44.0, help = "Reject quantized PNG files below this PSNR (dB)")]
    pub png_min_psnr: f64,
    #[arg(long, default_value_t = 1024, help = "PNG files smaller than this many bytes are only optimized losslessly")]
    pub png_quantize_min_bytes: usize,
    #[arg(long, default_value_t = 0, help = "Downscale PNG textures above this many pixels, keeping the logical size in the file (0 = off)")]
    pub max_texture_pixels: u64,
    #[arg(long, default_value_t = 0, help = "Smaller pixel limit for PNG files without an atlas file next to them (0 = same as --max-texture-pixels)")]
    pub max_background_pixels: u64,
    #[arg(long, default_value_t = 8192, help = "Largest PNG side allowed together with --max-texture-pixels")]
    pub max_texture_side: u32,
    #[arg(long, default_value_t = 88, help = "JPEG quality used with --lossy")]
    pub jpg_quality: u8,
    #[arg(long, default_value_t = 4.0, help = "Vorbis quality (-1 to 10) used with --lossy")]
    pub ogg_quality: f32,
    #[arg(long, help = "Vorbis quality for vocal tracks (files with \"voice\" in the name), defaults to --ogg-quality")]
    pub ogg_voice_quality: Option<f32>,
    #[arg(long, default_value_t = 144000, help = "Leave OGG files at or below this bitrate untouched")]
    pub ogg_skip_bitrate: u64,
    #[arg(long, help = "Never turn stereo OGG files with identical channels into mono")]
    pub no_mono: bool,
    #[arg(long, default_value_t = 26, help = "x264 CRF for videos with --lossy")]
    pub video_crf: u32,
    #[arg(long, default_value = "medium", help = "x264 preset for videos with --lossy")]
    pub video_preset: String,
    #[arg(long, default_value_t = 720, help = "Maximum video height with --lossy")]
    pub video_height: u32,
    #[arg(long, default_value_t = 0, help = "Cap the video frame rate with --lossy (0 keeps the original)")]
    pub video_fps_max: u32,
    #[arg(long, default_value = "128k", help = "AAC bitrate of re-encoded videos")]
    pub video_audio_bitrate: String,
    #[arg(long, default_value_t = 5.0, help = "Minimum percent a lossy result must save to be kept")]
    pub min_gain: f64,
    #[arg(long, help = "Folder that keeps optimized results by content hash so later runs reuse them")]
    pub store: Option<PathBuf>,
    #[arg(long, help = "Remove store entries that were not used in this run")]
    pub prune: bool,
    #[arg(long, help = "Write a JSON report of every processed file")]
    pub report: Option<PathBuf>,
    #[arg(long, help = "Append a Markdown summary table to this file")]
    pub summary: Option<PathBuf>,
    #[arg(long, help = "List files with identical contents")]
    pub duplicates: bool,
    #[arg(long, help = "Report the savings without writing any file")]
    pub dry_run: bool,
    #[arg(long, help = "Number of parallel workers (default: all cores)")]
    pub jobs: Option<usize>,
    #[arg(long, help = "Number of videos encoded at the same time (default: cores / 4)")]
    pub video_jobs: Option<usize>,
    #[arg(long, help = "List every optimized file")]
    pub verbose: bool,
    #[arg(long, help = "Exit with an error when a file fails to optimize")]
    pub strict: bool,
    #[arg(long = "skip", value_parser = ["png", "jpg", "json", "xml", "shader", "ogg", "video", "junk"], help = "Skip a kind of file (repeatable)")]
    pub skip: Vec<String>,
}

#[derive(Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Debug)]
pub enum Kind {
    Png,
    Jpg,
    Json,
    Xml,
    Shader,
    Ogg,
    Video,
    Junk,
}

impl Kind {
    pub fn name(self) -> &'static str {
        match self {
            Kind::Png => "png",
            Kind::Jpg => "jpg",
            Kind::Json => "json",
            Kind::Xml => "xml",
            Kind::Shader => "shader",
            Kind::Ogg => "ogg",
            Kind::Video => "video",
            Kind::Junk => "junk",
        }
    }

    fn lossy_only(self) -> bool {
        matches!(self, Kind::Ogg | Kind::Video)
    }
}

pub struct Settings {
    pub args: Args,
    pub keep: GlobSet,
    pub min_gain: f64,
    pub tools: media::Tools,
}

impl Settings {
    pub fn kept(&self, path: &Path) -> bool {
        let lower = path.to_string_lossy().replace('\\', "/").to_lowercase();
        let name = path.file_name().map(|n| n.to_string_lossy().to_lowercase()).unwrap_or_default();
        self.keep.is_match(&lower) || self.keep.is_match(&name)
    }

    pub fn lossy_for(&self, path: &Path) -> bool {
        self.args.lossy && !self.kept(path)
    }

    pub fn worth(&self, original: usize, candidate: usize) -> bool {
        (candidate as f64) < original as f64 * self.min_gain
    }

    pub fn texture_limit(&self, path: &Path) -> u64 {
        let limit = self.args.max_texture_pixels;
        let background = self.args.max_background_pixels;
        if limit == 0 || background == 0 || background >= limit {
            return limit;
        }
        let described = ["xml", "json", "txt"].iter().any(|e| path.with_extension(e).exists())
            || path.with_file_name("Animation.json").exists();
        if described { limit } else { background }
    }

    fn texture_fingerprint(&self, path: &Path) -> String {
        if self.args.max_texture_pixels == 0 || self.kept(path) {
            return String::new();
        }
        format!("|{}|{}", self.texture_limit(path), self.args.max_texture_side)
    }

    fn fingerprint(&self, kind: Kind, path: &Path) -> String {
        let a = &self.args;
        let lossy = self.lossy_for(path);
        let detail = match kind {
            Kind::Png => format!("{}|{}|{}|{}|{}|{}|{}|{}|{}|2", lossy, a.level, a.zopfli, a.png_quality, a.png_speed, a.png_dither, a.png_min_psnr, a.png_quantize_min_bytes, a.min_gain) + &self.texture_fingerprint(path),
            Kind::Jpg => format!("{}|{}|{}|{}", lossy, a.jpg_quality, a.min_gain, self.tools.jpegtran.is_some()),
            Kind::Ogg => format!("{}|{}|{}|{}|{}", lossy, crate::media::ogg_quality(self, path), a.ogg_skip_bitrate, a.no_mono, a.min_gain),
            Kind::Video => format!("{}|{}|{}|{}|{}|{}|{}", lossy, a.video_crf, a.video_preset, a.video_height, a.video_fps_max, a.video_audio_bitrate, a.min_gain),
            _ => String::new(),
        };
        format!("{}|{}|{}", env!("CARGO_PKG_VERSION"), kind.name(), detail)
    }
}

struct Task {
    paths: Vec<PathBuf>,
    kind: Kind,
    hash: blake3::Hash,
    size: u64,
}

#[derive(Default, Clone, Copy)]
struct Total {
    before: u64,
    after: u64,
    optimized: usize,
    files: usize,
}

#[derive(serde::Serialize)]
struct ReportEntry {
    path: String,
    kind: &'static str,
    before: u64,
    after: u64,
    source: &'static str,
}

struct Outcome {
    before: u64,
    after: u64,
    source: &'static str,
}

fn kind_of(path: &Path, skip: &[String]) -> Option<Kind> {
    let name = path.file_name()?.to_string_lossy().to_lowercase();
    let extension = path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let allowed = |kind: Kind| !skip.iter().any(|s| s == kind.name());
    if allowed(Kind::Junk) && (JUNK_FILES.contains(&name.as_str()) || JUNK_EXTENSIONS.contains(&extension.as_str())) {
        return Some(Kind::Junk);
    }
    let kind = match extension.as_str() {
        "png" => Kind::Png,
        "jpg" | "jpeg" => Kind::Jpg,
        "json" => Kind::Json,
        "xml" => Kind::Xml,
        "frag" | "vert" | "glsl" => Kind::Shader,
        "ogg" => Kind::Ogg,
        "mp4" | "mkv" | "mov" => Kind::Video,
        _ => return None,
    };
    if allowed(kind) { Some(kind) } else { None }
}

fn collect(roots: &[String]) -> Vec<PathBuf> {
    let mut files = Vec::new();
    for root in roots {
        let root = Path::new(root);
        if root.is_file() {
            files.push(root.to_path_buf());
            continue;
        }
        let walker = walkdir::WalkDir::new(root).follow_links(false).into_iter().filter_entry(|entry| {
            !(entry.file_type().is_dir() && SKIP_DIRS.contains(&entry.file_name().to_string_lossy().as_ref()))
        });
        for entry in walker.flatten() {
            if entry.file_type().is_file() {
                files.push(entry.into_path());
            }
        }
    }
    files
}

fn format_size(size: u64) -> String {
    let mut value = size as f64;
    for unit in ["B", "KB", "MB", "GB"] {
        if value < 1024.0 || unit == "GB" {
            return if unit == "B" { format!("{} B", size) } else { format!("{:.1} {}", value, unit) };
        }
        value /= 1024.0;
    }
    unreachable!()
}

fn optimize_bytes(kind: Kind, path: &Path, data: &[u8], settings: &Settings) -> Result<Option<Vec<u8>>> {
    match kind {
        Kind::Png => image::optimize_png(path, data, settings),
        Kind::Jpg => image::optimize_jpg(path, data, settings),
        Kind::Json => Ok(text::optimize_json(data)),
        Kind::Xml => Ok(text::optimize_xml(data)),
        Kind::Shader => Ok(text::optimize_shader(data)),
        Kind::Ogg => media::optimize_ogg(path, data, settings),
        Kind::Video => media::optimize_video(path, data, settings),
        Kind::Junk => Ok(None),
    }
}

fn write_all(paths: &[PathBuf], data: &[u8]) -> Result<()> {
    for path in paths {
        let temp = path.with_extension(format!(
            "{}.optimizing",
            path.extension().map(|e| e.to_string_lossy().to_string()).unwrap_or_default()
        ));
        fs::write(&temp, data)?;
        fs::rename(&temp, path)?;
    }
    Ok(())
}

fn run_task(task: &Task, settings: &Settings, store: Option<&store::Store>) -> Result<Outcome> {
    let first = &task.paths[0];
    let fingerprint = settings.fingerprint(task.kind, first);
    if let Some(store) = store {
        if let Some(entry) = store.get(&task.hash, &fingerprint) {
            return Ok(match entry {
                store::Entry::Unchanged => Outcome { before: task.size, after: task.size, source: "store" },
                store::Entry::Optimized(data) => {
                    if !settings.args.dry_run {
                        write_all(&task.paths, &data)?;
                    }
                    Outcome { before: task.size, after: data.len() as u64, source: "store" }
                }
            });
        }
    }

    let original = fs::read(first)?;
    let result = optimize_bytes(task.kind, first, &original, settings)?
        .filter(|data| data.len() < original.len() || image::has_logical_size(data));
    if let Some(store) = store {
        store.put(&task.hash, &fingerprint, result.as_deref());
    }
    match result {
        Some(data) => {
            if !settings.args.dry_run {
                write_all(&task.paths, &data)?;
            }
            Ok(Outcome { before: original.len() as u64, after: data.len() as u64, source: "encoded" })
        }
        None => Ok(Outcome { before: original.len() as u64, after: original.len() as u64, source: "encoded" }),
    }
}

fn main() {
    std::process::exit(match real_main() {
        Ok(code) => code,
        Err(error) => {
            eprintln!("error: {error:#}");
            2
        }
    });
}

fn real_main() -> Result<i32> {
    let args = Args::parse();
    let started = Instant::now();
    let cores = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1);
    let jobs = args.jobs.unwrap_or(cores).max(1);
    let video_jobs = args.video_jobs.unwrap_or((cores / 4).max(1)).max(1);
    rayon::ThreadPoolBuilder::new().num_threads(jobs).build_global().ok();

    let mut keep = GlobSetBuilder::new();
    let mut patterns: Vec<String> = args.keep.iter().map(|k| k.to_lowercase()).collect();
    if !args.no_default_keep {
        patterns.extend(DEFAULT_KEEP.iter().map(|s| s.to_string()));
    }
    for pattern in &patterns {
        keep.add(Glob::new(pattern)?);
    }

    let tools = media::Tools::detect();
    if args.lossy && tools.ffmpeg.is_none() {
        eprintln!("ffmpeg was not found, OGG and video re-encoding are disabled");
    }
    let settings = Settings {
        min_gain: (1.0 - args.min_gain / 100.0).max(0.0),
        keep: keep.build()?,
        tools,
        args: args.clone(),
    };

    let roots: Vec<String> = args.paths.iter().filter(|p| Path::new(p).exists()).cloned().collect();
    if roots.is_empty() {
        println!("Nothing to optimize");
        return Ok(0);
    }

    let files = collect(&roots);
    let junk: Vec<PathBuf> = files.iter().filter(|p| kind_of(p, &args.skip) == Some(Kind::Junk)).cloned().collect();
    let candidates: Vec<(PathBuf, Kind)> = files
        .iter()
        .filter_map(|p| kind_of(p, &args.skip).map(|k| (p.clone(), k)))
        .filter(|(_, k)| *k != Kind::Junk)
        .filter(|(_, k)| !(k.lossy_only() && (!args.lossy || settings.tools.ffmpeg.is_none())))
        .collect();

    let hashed: Vec<(PathBuf, Kind, blake3::Hash, u64)> = candidates
        .into_par_iter()
        .filter_map(|(path, kind)| {
            let data = fs::read(&path).ok()?;
            Some((path, kind, blake3::hash(&data), data.len() as u64))
        })
        .collect();

    let mut groups: HashMap<(blake3::Hash, Kind), Task> = HashMap::new();
    for (path, kind, hash, size) in hashed {
        groups
            .entry((hash, kind))
            .or_insert_with(|| Task { paths: Vec::new(), kind, hash, size })
            .paths
            .push(path);
    }
    let mut tasks: Vec<Task> = groups.into_values().collect();
    for task in &mut tasks {
        task.paths.sort();
    }
    tasks.sort_by(|a, b| b.size.cmp(&a.size).then_with(|| a.paths[0].cmp(&b.paths[0])));
    let (video_tasks, tasks): (Vec<Task>, Vec<Task>) = tasks.into_iter().partition(|t| t.kind == Kind::Video);

    let store = match &args.store {
        Some(dir) => Some(store::Store::open(dir)?),
        None => None,
    };

    let total_tasks = tasks.len() + video_tasks.len();
    let done = AtomicUsize::new(0);
    let totals: Mutex<BTreeMap<Kind, Total>> = Mutex::new(BTreeMap::new());
    let report: Mutex<Vec<ReportEntry>> = Mutex::new(Vec::new());
    let errors = AtomicUsize::new(0);
    let reused = AtomicUsize::new(0);

    let handle = |task: &Task| {
        let outcome = run_task(task, &settings, store.as_ref());
        let finished = done.fetch_add(1, Ordering::Relaxed) + 1;
        if finished % 250 == 0 || finished == total_tasks {
            eprintln!("[{finished}/{total_tasks}] {:.0}s", started.elapsed().as_secs_f64());
        }
        match outcome {
            Ok(outcome) => {
                if outcome.source == "store" {
                    reused.fetch_add(1, Ordering::Relaxed);
                }
                let copies = task.paths.len() as u64;
                let mut totals = totals.lock().unwrap();
                let total = totals.entry(task.kind).or_default();
                total.before += outcome.before * copies;
                total.after += outcome.after * copies;
                total.files += task.paths.len();
                if outcome.after < outcome.before {
                    total.optimized += task.paths.len();
                    if args.verbose {
                        println!("{}: {} -> {}", task.paths[0].display(), format_size(outcome.before), format_size(outcome.after));
                    }
                }
                drop(totals);
                if args.report.is_some() {
                    let mut report = report.lock().unwrap();
                    for path in &task.paths {
                        report.push(ReportEntry {
                            path: path.to_string_lossy().replace('\\', "/"),
                            kind: task.kind.name(),
                            before: outcome.before,
                            after: outcome.after,
                            source: outcome.source,
                        });
                    }
                }
            }
            Err(error) => {
                errors.fetch_add(1, Ordering::Relaxed);
                eprintln!("Left {} untouched: {error:#}", task.paths[0].display());
            }
        }
    };

    std::thread::scope(|scope| {
        if !video_tasks.is_empty() {
            let pool = rayon::ThreadPoolBuilder::new().num_threads(video_jobs).build().expect("video pool");
            let handle = &handle;
            let video_tasks = &video_tasks;
            scope.spawn(move || pool.install(|| video_tasks.par_iter().with_max_len(1).for_each(handle)));
        }
        tasks.par_iter().with_max_len(1).for_each(&handle);
    });

    let mut junk_total = Total::default();
    for path in &junk {
        let size = fs::metadata(path).map(|m| m.len()).unwrap_or(0);
        if !args.dry_run {
            let _ = fs::remove_file(path);
        }
        junk_total.before += size;
        junk_total.optimized += 1;
        junk_total.files += 1;
    }
    let mut totals = totals.into_inner().unwrap();
    if junk_total.files > 0 {
        totals.insert(Kind::Junk, junk_total);
    }

    if let Some(store) = &store {
        if args.prune && !args.dry_run {
            let removed = store.prune();
            if removed > 0 {
                println!("Pruned {removed} unused store entries");
            }
        }
    }

    let mut lines = Vec::new();
    let mut saved_total = 0u64;
    let mut before_total = 0u64;
    for (kind, total) in &totals {
        if total.before == 0 {
            continue;
        }
        let saved = total.before - total.after;
        saved_total += saved;
        before_total += total.before;
        lines.push((kind.name().to_uppercase(), *total, saved));
        println!(
            "{}: {}/{} files optimized, {} -> {} (saved {}, {:.1}%)",
            kind.name().to_uppercase(),
            total.optimized,
            total.files,
            format_size(total.before),
            format_size(total.after),
            format_size(saved),
            saved as f64 * 100.0 / total.before as f64
        );
    }
    let reused = reused.into_inner();
    if reused > 0 {
        println!("Reused {reused} results from the store");
    }
    if args.duplicates {
        let mut by_hash: HashMap<blake3::Hash, Vec<PathBuf>> = HashMap::new();
        for path in &files {
            if let Ok(data) = fs::read(path) {
                by_hash.entry(blake3::hash(&data)).or_default().push(path.clone());
            }
        }
        for paths in by_hash.values().filter(|p| p.len() > 1) {
            let names: Vec<String> = paths.iter().map(|p| p.display().to_string()).collect();
            println!("Duplicates: {}", names.join(", "));
        }
    }
    let percent = if before_total > 0 { saved_total as f64 * 100.0 / before_total as f64 } else { 0.0 };
    let elapsed = started.elapsed().as_secs_f64();
    println!(
        "{} {} in total ({:.1}%) in {:.1}s",
        if args.dry_run { "Would save" } else { "Saved" },
        format_size(saved_total),
        percent,
        elapsed
    );

    if let Some(path) = &args.summary {
        let mut out = fs::OpenOptions::new().create(true).append(true).open(path)?;
        writeln!(out, "| Kind | Optimized | Before | After | Saved |")?;
        writeln!(out, "|---|---|---|---|---|")?;
        for (name, total, saved) in &lines {
            writeln!(
                out,
                "| {} | {}/{} | {} | {} | {} ({:.1}%) |",
                name,
                total.optimized,
                total.files,
                format_size(total.before),
                format_size(total.after),
                format_size(*saved),
                *saved as f64 * 100.0 / total.before as f64
            )?;
        }
        writeln!(
            out,
            "| **Total** | | {} | {} | **{} ({:.1}%)** |\n\nReused {} results from the store, took {:.0}m {:.0}s.\n",
            format_size(before_total),
            format_size(before_total - saved_total),
            format_size(saved_total),
            percent,
            reused,
            (elapsed / 60.0).floor(),
            elapsed % 60.0
        )?;
    }

    if let Some(path) = &args.report {
        let mut entries = report.into_inner().unwrap();
        entries.sort_by(|a, b| a.path.cmp(&b.path));
        fs::write(path, serde_json::to_vec_pretty(&entries)?)?;
    }

    let errors = errors.into_inner();
    if errors > 0 {
        println!("{errors} files could not be optimized and were left untouched");
    }
    Ok(if errors > 0 && args.strict { 1 } else { 0 })
}
