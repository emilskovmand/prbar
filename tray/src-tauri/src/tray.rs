//! The tray icon, what it says, and its menu.

use crate::{engine, panel, platform, settings};
use serde_json::Value;
use tauri::{
    image::Image,
    include_image,
    menu::{CheckMenuItem, Menu, MenuBuilder, MenuItem, Submenu},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Manager, Wry,
};
use tauri_plugin_autostart::ManagerExt;

const PLAIN: Image<'_> = include_image!("icons/tray.png");
const NEEDS_YOU: Image<'_> = include_image!("icons/tray-needs-you.png");
const FAILING: Image<'_> = include_image!("icons/tray-failing.png");

const DISTRIBUTION: &str = "distribution:";

pub fn create(app: &AppHandle) -> tauri::Result<()> {
    TrayIconBuilder::with_id("tray")
        .icon(PLAIN)
        .tooltip("PRBar")
        .menu(&menu(app)?)
        .show_menu_on_left_click(false)
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left, button_state: MouseButtonState::Up, rect, ..
            } = event
            {
                panel::toggle(tray.app_handle(), rect);
            }
        })
        .on_menu_event(|app, event| chosen(app, event.id().as_ref()))
        .build(app)?;
    Ok(())
}

fn menu(app: &AppHandle) -> tauri::Result<Menu<Wry>> {
    let settings = app.state::<settings::Store>().get();
    let check = |id: &str, text: &str, on: bool| CheckMenuItem::with_id(app, id, text, true, on, None::<&str>);
    let mut menu = MenuBuilder::new(app)
        // Linux only shows the menu when the icon is clicked.
        .item(&MenuItem::with_id(app, "show", "Show PRBar", true, None::<&str>)?)
        .item(&MenuItem::with_id(app, "refresh", "Refresh Now", true, None::<&str>)?)
        .separator();

    let distributions = platform::distributions();
    if distributions.len() > 1 {
        let submenu = Submenu::with_id(app, "distributions", "WSL Distribution", true)?;
        let current = settings.distribution.as_ref().or(distributions.first());
        for name in &distributions {
            submenu.append(&check(&format!("{DISTRIBUTION}{name}"), name, Some(name) == current)?)?;
        }
        menu = menu.item(&submenu);
    }
    menu.item(&check("notifications", "Notifications", settings.notifications)?)
        .item(&check("keep-open", "Keep Panel on Top", settings.keep_open)?)
        .item(&check("autostart", "Open at Login", app.autolaunch().is_enabled().unwrap_or(false))?)
        .separator()
        .item(&MenuItem::with_id(app, "quit", "Quit PRBar", true, None::<&str>)?)
        .build()
}

fn chosen(app: &AppHandle, id: &str) {
    let settings = app.state::<settings::Store>();
    let engine = app.state::<engine::Engine>();
    match id {
        "show" => return panel::show(app),
        "refresh" => return drop(engine.refresh()),
        "quit" => return app.exit(0),
        "notifications" => settings.change(|s| s.notifications = !s.notifications),
        "keep-open" => settings.change(|s| s.keep_open = !s.keep_open),
        "autostart" => {
            let autostart = app.autolaunch();
            let result = if autostart.is_enabled().unwrap_or(false) { autostart.disable() } else { autostart.enable() };
            if let Err(error) = result {
                eprintln!("PRBar: couldn't change opening at login: {error}");
            }
        }
        _ => {
            let Some(name) = id.strip_prefix(DISTRIBUTION) else { return };
            settings.change(|s| s.distribution = Some(name.to_owned()));
            engine.restart();
        }
    }
    // So its check marks say what is true now.
    if let (Some(tray), Ok(menu)) = (app.tray_by_id("tray"), menu(app)) {
        let _ = tray.set_menu(Some(menu));
    }
}

/// Shows the counts; without any, prbar isn't running.
pub fn update(app: &AppHandle, counts: Option<&Value>) {
    let Some(tray) = app.tray_by_id("tray") else { return };
    let count = |key: &str| counts.and_then(|c| c[key].as_u64()).unwrap_or(0);
    let icon = if count("needsYou") > 0 {
        NEEDS_YOU
    } else if count("failing") > 0 {
        FAILING
    } else {
        PLAIN
    };
    let _ = tray.set_icon(Some(icon));
    let _ = tray.set_tooltip(Some(counts.map_or("PRBar isn't running; open it to see why".into(), tooltip)));
}

/// Windows cuts a tooltip off after 127 characters, so it's kept short.
fn tooltip(counts: &Value) -> String {
    let count = |key: &str| counts[key].as_u64().unwrap_or(0);
    let lines: Vec<String> = [
        (count("needsYou"), "waiting on you"),
        (count("agentsRunning") + count("subagentsRunning"), "agents running"),
        (count("ready"), "ready for review"),
        (count("drafts"), "drafts"),
        (count("failing"), "failing or conflicts"),
    ]
    .into_iter()
    .filter(|(count, _)| *count > 0)
    .map(|(count, what)| format!("{count} {what}"))
    .collect();
    if lines.is_empty() {
        "PRBar".into()
    } else {
        lines.join("\n")
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    #[test]
    fn the_tooltip_lists_what_there_is_and_fits() {
        assert_eq!(super::tooltip(&json!({ "ready": 0 })), "PRBar");
        assert_eq!(
            super::tooltip(&json!({ "ready": 2, "agentsRunning": 1, "subagentsRunning": 3 })),
            "4 agents running\n2 ready for review"
        );
        let full = json!({ "needsYou": 99, "ready": 999, "drafts": 999, "failing": 999, "agentsRunning": 999, "subagentsRunning": 0 });
        assert!(super::tooltip(&full).len() < 128);
    }
}
