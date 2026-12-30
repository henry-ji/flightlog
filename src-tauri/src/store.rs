use std::{
    fs, io::{self, Write}, path::{Path, PathBuf}, sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};
use tempfile::NamedTempFile;

pub struct Store(pub PathBuf, pub Mutex<()>);
pub const LIMIT: usize = 20 * 1024 * 1024;

fn filename(channel: &str) -> io::Result<&'static str> {
    match channel {
        "data" => Ok("flightlog.json"),
        "settings" => Ok("settings.json"),
        "local" => Ok("local.json"),
        _ => Err(io::Error::new(io::ErrorKind::InvalidInput, "unknown channel")),
    }
}

pub fn replace(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let mut tmp = NamedTempFile::new_in(path.parent().unwrap())?;
    tmp.write_all(bytes)?;
    tmp.as_file().sync_all()?;
    tmp.persist(path)?;
    Ok(())
}

impl Store {
    pub fn read(&self, channel: &str) -> io::Result<Option<String>> {
        match fs::read_to_string(self.0.join(filename(channel)?)) {
            Ok(text) => Ok(Some(text)),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(e),
        }
    }

    pub fn write(&self, channel: &str, text: &str) -> io::Result<()> {
        let name = filename(channel)?;
        if text.len() > LIMIT || !serde_json::from_str::<serde_json::Value>(text)
            .is_ok_and(|v| v.is_object() && (channel != "data" || v["flights"].is_array())) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid document"));
        }
        let _guard = self.1.lock().map_err(|_| io::Error::other("store unavailable"))?;
        fs::create_dir_all(&self.0)?;
        if let Some(old) = self.read(channel)? {
            if old == text { return Ok(()); }
            // Keep API keys and GitHub credentials out of historical copies.
            if channel == "data" {
                let dir = self.0.join("backups");
                fs::create_dir_all(&dir)?;
                let stamp = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_nanos();
                let mut backup = NamedTempFile::new_in(&dir)?;
                backup.write_all(old.as_bytes())?;
                backup.as_file().sync_all()?;
                backup.persist_noclobber(dir.join(format!("flightlog-{stamp:020}.json")))?;
                let mut files: Vec<_> = fs::read_dir(dir)?.filter_map(Result::ok)
                    .map(|entry| entry.path()).filter(|p| p.file_name().and_then(|n| n.to_str())
                        .is_some_and(|s| s.starts_with("flightlog-") && s.ends_with(".json")))
                    .collect();
                files.sort();
                for path in files.iter().rev().skip(40) { fs::remove_file(path)?; }
            }
        }
        replace(&self.0.join(name), text.as_bytes())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn round_trip() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store(dir.path().into(), Mutex::new(()));
        assert!(store.read("../data").is_err());
        assert!(store.read("data").unwrap().is_none());
        let text = r#"{"flights":[],"deleted":{"x":"2026-12-01"},"fieldTs":{}}"#;
        store.write("data", text).unwrap();
        assert!(store.write("data", "{}").is_err());
        assert_eq!(store.read("data").unwrap().unwrap(), text);
        for i in 0..43 {
            store.write("data", &format!(r#"{{"flights":[],"n":{i}}}"#)).unwrap();
        }
        assert_eq!(fs::read_dir(dir.path().join("backups")).unwrap().count(), 40);
    }
}
