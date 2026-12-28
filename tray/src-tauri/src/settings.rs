//! What the tray menu lets you choose, kept in a small file.

use serde::{Deserialize, Serialize};
use std::{fs, path::PathBuf, sync::Mutex};

#[derive(Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub notifications: bool,
    pub keep_open: bool,
    /// The WSL distribution the agents run in; WSL's own default when it isn't set.
    pub distribution: Option<String>,
}

impl Default for Settings {
    fn default() -> Self {
        Settings { notifications: true, keep_open: false, distribution: None }
    }
}

pub struct Store {
    path: PathBuf,
    settings: Mutex<Settings>,
}

impl Store {
    pub fn load(path: PathBuf) -> Self {
        let settings = fs::read(&path).ok().and_then(|data| serde_json::from_slice(&data).ok()).unwrap_or_default();
        Store { path, settings: Mutex::new(settings) }
    }

    pub fn get(&self) -> Settings {
        self.settings.lock().unwrap().clone()
    }

    pub fn change(&self, change: impl FnOnce(&mut Settings)) {
        let mut settings = self.settings.lock().unwrap();
        change(&mut settings);
        let saved = self
            .path
            .parent()
            .map_or(Ok(()), fs::create_dir_all)
            .and_then(|()| fs::write(&self.path, serde_json::to_vec_pretty(&*settings).unwrap_or_default()));
        if let Err(error) = saved {
            eprintln!("PRBar: couldn't save the settings: {error}");
        }
    }
}
