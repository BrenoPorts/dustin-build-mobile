use anyhow::Result;
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

pub enum Entry {
    Unchanged,
    Optimized(Vec<u8>),
}

pub struct Store {
    root: PathBuf,
    used: Mutex<HashSet<PathBuf>>,
}

const UNCHANGED: &[u8] = b"\0funkin-optimizer:unchanged\0";

impl Store {
    pub fn open(root: &Path) -> Result<Store> {
        fs::create_dir_all(root)?;
        Ok(Store { root: root.to_path_buf(), used: Mutex::new(HashSet::new()) })
    }

    fn entry_path(&self, hash: &blake3::Hash, fingerprint: &str) -> PathBuf {
        let mut hasher = blake3::Hasher::new();
        hasher.update(hash.as_bytes());
        hasher.update(fingerprint.as_bytes());
        let key = hasher.finalize().to_hex();
        self.root.join(&key[..2]).join(&key[2..])
    }

    pub fn get(&self, hash: &blake3::Hash, fingerprint: &str) -> Option<Entry> {
        let path = self.entry_path(hash, fingerprint);
        let data = fs::read(&path).ok()?;
        self.used.lock().unwrap().insert(path);
        if data == UNCHANGED {
            return Some(Entry::Unchanged);
        }
        let (checksum, body) = data.split_at_checked(32)?;
        if blake3::hash(body).as_bytes() != checksum {
            return None;
        }
        Some(Entry::Optimized(body.to_vec()))
    }

    pub fn put(&self, hash: &blake3::Hash, fingerprint: &str, data: Option<&[u8]>) {
        let path = self.entry_path(hash, fingerprint);
        if let Some(parent) = path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let content = match data {
            Some(body) => {
                let mut content = Vec::with_capacity(body.len() + 32);
                content.extend_from_slice(blake3::hash(body).as_bytes());
                content.extend_from_slice(body);
                content
            }
            None => UNCHANGED.to_vec(),
        };
        let temp = path.with_extension("tmp");
        if fs::write(&temp, content).is_ok() {
            let _ = fs::rename(&temp, &path);
        }
        self.used.lock().unwrap().insert(path);
    }

    pub fn prune(&self) -> usize {
        let used = self.used.lock().unwrap();
        let mut removed = 0;
        for entry in walkdir::WalkDir::new(&self.root).into_iter().flatten() {
            if entry.file_type().is_file() && !used.contains(entry.path()) {
                if fs::remove_file(entry.path()).is_ok() {
                    removed += 1;
                }
            }
        }
        removed
    }
}
