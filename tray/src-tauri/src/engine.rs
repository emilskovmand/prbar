//! Runs `prbar --watch` and passes on what it reports. It is started again when it stops.

use crate::{platform, settings, tray};
use serde_json::{json, Value};
use std::{
    io::{BufRead, BufReader, Read, Write},
    process::{Child, ChildStdin, Stdio},
    sync::Mutex,
    thread,
    time::{Duration, Instant},
};
use tauri::{AppHandle, Emitter, Manager};
use tauri_plugin_notification::NotificationExt;

#[derive(Default)]
pub struct Engine {
    state: Mutex<Option<Value>>,
    error: Mutex<Option<String>>,
    /// Closing it stops prbar, which also happens by itself when this app ends.
    input: Mutex<Option<ChildStdin>>,
}

impl Engine {
    pub fn latest(&self) -> Value {
        json!({ "state": *self.state.lock().unwrap(), "error": *self.error.lock().unwrap() })
    }

    pub fn refresh(&self) -> Result<(), String> {
        match self.input.lock().unwrap().as_mut() {
            Some(input) => writeln!(input, "refresh").and_then(|()| input.flush()).map_err(|e| e.to_string()),
            None => Err("PRBar isn't running yet".into()),
        }
    }

    /// Stops prbar, which starts it again with the current settings.
    pub fn restart(&self) {
        *self.state.lock().unwrap() = None;
        self.input.lock().unwrap().take();
    }
}

pub fn start(app: &AppHandle) {
    let app = app.clone();
    thread::spawn(move || {
        let mut wait = Duration::from_secs(2);
        loop {
            let started = Instant::now();
            let error = run(&app);
            if let Some(error) = error {
                let engine = app.state::<Engine>();
                *engine.error.lock().unwrap() = Some(error);
                let _ = app.emit("report", engine.latest());
                tray::update(&app, None);
                // Something that keeps failing (no WSL, say) is tried less and less often.
                wait = if started.elapsed() > Duration::from_secs(60) { Duration::from_secs(2) } else { wait * 2 };
                thread::sleep(wait.min(Duration::from_secs(60)));
            }
        }
    });
}

/// Runs prbar until it stops, and returns why, or nothing when it was asked to.
fn run(app: &AppHandle) -> Option<String> {
    let engine = app.state::<Engine>();
    let distribution = app.state::<settings::Store>().get().distribution;
    let binary = match app.path().resource_dir() {
        Ok(folder) => folder.join("engine/prbar"),
        Err(error) => return Some(error.to_string()),
    };
    let mut child = match platform::engine(&binary, distribution.as_deref()).and_then(|mut command| {
        let command = command.arg("--watch").stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
        command.spawn().map_err(|e| platform::explain(&e.to_string()))
    }) {
        Ok(child) => child,
        Err(error) => return Some(error),
    };
    *engine.input.lock().unwrap() = child.stdin.take();

    let errors = read_errors(&mut child);
    let mut said = String::new();
    for line in BufReader::new(child.stdout.take()?).lines().map_while(Result::ok) {
        match serde_json::from_str::<Value>(&line) {
            Ok(report) => receive(app, &engine, report),
            // WSL writes its own errors here too.
            Err(_) if !line.trim().is_empty() => said = line.trim().to_owned(),
            Err(_) => {}
        }
    }

    let status = child.wait();
    let errors = errors.join().unwrap_or_default();
    // Still there, unless `restart` closed it.
    engine.input.lock().unwrap().take()?;
    let message = errors.lines().rev().map(str::trim).find(|line| !line.is_empty()).map(str::to_owned);
    Some(platform::explain(&message.or((!said.is_empty()).then_some(said)).unwrap_or_else(|| match status {
        Ok(status) => format!("prbar stopped ({status})"),
        Err(error) => error.to_string(),
    })))
}

/// The end of what prbar writes about problems, read while it runs so that a lot of it can't block it.
fn read_errors(child: &mut Child) -> thread::JoinHandle<String> {
    let stderr = child.stderr.take();
    thread::spawn(move || {
        let mut tail = Vec::new();
        let mut buffer = [0; 4096];
        if let Some(mut stderr) = stderr {
            while let Ok(count @ 1..) = stderr.read(&mut buffer) {
                tail.extend_from_slice(&buffer[..count]);
                if tail.len() > 16384 {
                    tail.drain(..tail.len() - 4096);
                }
            }
        }
        String::from_utf8_lossy(&tail).into_owned()
    })
}

fn receive(app: &AppHandle, engine: &Engine, mut report: Value) {
    let state = report["state"].take();
    if state.is_object() {
        tray::update(app, Some(&state["counts"]));
        *engine.state.lock().unwrap() = Some(state);
        *engine.error.lock().unwrap() = None;
        let _ = app.emit("report", engine.latest());
    }
    let change = &report["notification"];
    // An agent finishing a turn happens all day long, so it isn't notified about.
    if change.is_object() && change["kind"] != "agentFinished" && app.state::<settings::Store>().get().notifications {
        let text = |key: &str| change[key].as_str().unwrap_or_default().to_owned();
        let body = format!("{}\n{}", text("subtitle"), text("body"));
        if let Err(error) = app.notification().builder().title(text("title")).body(body).show() {
            eprintln!("PRBar: couldn't notify: {error}");
        }
    }
}
