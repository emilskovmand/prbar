//! The PRBar tray app for Windows and Linux. The Linux `prbar` command reads GitHub and the agents, on
//! Windows inside WSL, where the agents run; this shows what it reports.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod engine;
mod panel;
mod platform;
mod settings;
mod tray;

use serde_json::Value;
use tauri::{AppHandle, Manager, State};

/// The newest report, for a page that starts after it came in.
#[tauri::command]
fn latest(engine: State<engine::Engine>) -> Value {
    engine.latest()
}

#[tauri::command]
fn refresh(engine: State<engine::Engine>) -> Result<(), String> {
    engine.refresh()
}

#[tauri::command]
fn hide(app: AppHandle) {
    panel::hide(&app);
}

#[tauri::command]
fn fit(app: AppHandle, height: f64) {
    panel::fit(&app, height);
}

/// Opens a PR in the browser, or a chat in the app it belongs to. Only links PRBar itself makes.
#[tauri::command]
fn open_link(url: &str) -> Result<(), String> {
    const ALLOWED: [&str; 3] = ["https://github.com/", "codex://threads/", "t3code://threads/"];
    if !ALLOWED.iter().any(|start| url.starts_with(start)) {
        return Err("This link can't be opened".into());
    }
    let open = |url: &str| tauri_plugin_opener::open_url(url, None::<&str>).map_err(|e| e.to_string());
    open(url).or_else(|error| match url.strip_prefix("t3code://threads") {
        // T3's hosted app opens the same thread.
        Some(thread) => open(&format!("https://app.t3.codes/threads{thread}")),
        None => Err(error),
    })
}

/// Resumes a finished Claude Code chat in a new terminal.
#[tauri::command]
fn resume(settings: State<settings::Store>, session: &str, folder: &str) -> Result<(), String> {
    // It becomes part of a shell command.
    if session.is_empty() || !session.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
        return Err("This chat can't be resumed".into());
    }
    platform::resume(settings.get().distribution.as_deref(), session, folder)
}

fn main() {
    // Shows the panel at once and keeps it open, to look at it without clicking the tray icon.
    let show = std::env::args().any(|arg| arg == "--show");

    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| panel::show(app)))
        .plugin(tauri_plugin_autostart::Builder::new().build())
        .plugin(tauri_plugin_notification::init())
        .invoke_handler(tauri::generate_handler![latest, refresh, hide, fit, open_link, resume])
        .manage(panel::Panel::default())
        .setup(move |app| {
            let handle = app.handle();
            app.manage(settings::Store::load(app.path().app_config_dir()?.join("settings.json")));
            app.manage(engine::Engine::default());
            tray::create(handle)?;
            panel::watch_focus(handle);
            engine::start(handle);
            if show {
                app.state::<panel::Panel>().pin();
                panel::show(handle);
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("PRBar couldn't start")
        .run(|_, _| {});
}
