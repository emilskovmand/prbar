//! The panel's window: next to the tray icon, as tall as what's in it, and gone when you click elsewhere.

use crate::settings;
use std::{
    sync::Mutex,
    time::{Duration, Instant},
};
use tauri::{AppHandle, LogicalSize, Manager, PhysicalPosition, PhysicalRect, Rect, WebviewWindow, WindowEvent};

const WIDTH: f64 = 400.0;
const MAX_HEIGHT: f64 = 680.0;
const MARGIN: f64 = 8.0;

#[derive(Default)]
pub struct Panel(Mutex<Inner>);

#[derive(Default)]
struct Inner {
    /// Where the tray icon was when it was last clicked, which Linux doesn't say.
    icon: Option<Rect>,
    hidden_at: Option<Instant>,
    pinned: bool,
}

impl Panel {
    pub fn pin(&self) {
        self.0.lock().unwrap().pinned = true;
    }
}

fn window(app: &AppHandle) -> Option<WebviewWindow> {
    app.get_webview_window("panel")
}

pub fn show(app: &AppHandle) {
    let Some(window) = window(app) else { return };
    place(app, &window);
    let _ = window.show();
    let _ = window.set_focus();
}

pub fn hide(app: &AppHandle) {
    let Some(window) = window(app) else { return };
    let _ = window.hide();
    app.state::<Panel>().0.lock().unwrap().hidden_at = Some(Instant::now());
}

/// A click on the tray icon.
pub fn toggle(app: &AppHandle, icon: Rect) {
    let visible = window(app).is_some_and(|window| window.is_visible().unwrap_or(false));
    let just_hidden = {
        let panel = app.state::<Panel>();
        let mut inner = panel.0.lock().unwrap();
        inner.icon = Some(icon);
        // Clicking the icon already took the focus from an open panel, which hid it.
        inner.hidden_at.is_some_and(|at| at.elapsed() < Duration::from_millis(400))
    };
    if visible {
        hide(app);
    } else if !just_hidden {
        show(app);
    }
}

pub fn watch_focus(app: &AppHandle) {
    let Some(window) = window(app) else { return };
    let app = app.clone();
    window.on_window_event(move |event| match event {
        WindowEvent::Focused(false) => {
            let stays = app.state::<Panel>().0.lock().unwrap().pinned || app.state::<settings::Store>().get().keep_open;
            if !stays {
                hide(&app);
            }
        }
        // Alt+F4 closes the panel, not PRBar.
        WindowEvent::CloseRequested { api, .. } => {
            api.prevent_close();
            hide(&app);
        }
        _ => {}
    });
}

pub fn fit(app: &AppHandle, height: f64) {
    let Some(window) = window(app) else { return };
    let room =
        work_area(app, &window).map_or(MAX_HEIGHT, |(area, scale)| f64::from(area.size.height) / scale - 2.0 * MARGIN);
    let _ = window.set_size(LogicalSize::new(WIDTH, height.min(MAX_HEIGHT).min(room)));
    place(app, &window);
}

/// The screen the tray icon is on, without the taskbar, and its scale.
fn work_area(app: &AppHandle, window: &WebviewWindow) -> Option<(PhysicalRect<i32, u32>, f64)> {
    let icon = app.state::<Panel>().0.lock().unwrap().icon;
    let monitor = icon
        .and_then(|icon| {
            let at: PhysicalPosition<f64> = icon.position.to_physical(1.0);
            window.monitor_from_point(at.x, at.y).ok().flatten()
        })
        .or_else(|| window.primary_monitor().ok().flatten())
        .or_else(|| window.available_monitors().ok()?.into_iter().next())?;
    Some((*monitor.work_area(), monitor.scale_factor()))
}

fn place(app: &AppHandle, window: &WebviewWindow) {
    let (Some((area, scale)), Ok(size)) = (work_area(app, window), window.outer_size()) else { return };
    let icon = app.state::<Panel>().0.lock().unwrap().icon.map(|icon| {
        let position: PhysicalPosition<f64> = icon.position.to_physical(scale);
        let size = icon.size.to_physical::<f64>(scale);
        (position.x + size.width / 2.0, position.y + size.height / 2.0)
    });
    let _ = window.set_position(position(
        (
            f64::from(area.position.x),
            f64::from(area.position.y),
            f64::from(area.size.width),
            f64::from(area.size.height),
        ),
        (f64::from(size.width), f64::from(size.height)),
        icon,
        MARGIN * scale,
    ));
}

/// Centered on the icon at the edge of the screen it is nearest to; without one, in the corner where
/// the system has its tray.
fn position(
    area: (f64, f64, f64, f64),
    size: (f64, f64),
    icon: Option<(f64, f64)>,
    margin: f64,
) -> PhysicalPosition<f64> {
    let (left, top, width, height) = area;
    let right = left + width - size.0 - margin;
    let bottom = top + height - size.1 - margin;
    let (x, low) = match icon {
        Some((x, y)) => (x - size.0 / 2.0, y > top + height / 2.0),
        None => (right, cfg!(windows)),
    };
    PhysicalPosition::new(x.min(right).max(left + margin), if low { bottom.max(top) } else { top + margin })
}

#[cfg(test)]
mod tests {
    use super::position;

    #[test]
    fn stays_on_the_screen_next_to_the_icon() {
        let area = (0.0, 0.0, 1920.0, 1040.0); // a 40 pixel taskbar below it
        let at = |icon| {
            let p = position(area, (400.0, 600.0), icon, 8.0);
            (p.x, p.y)
        };
        assert_eq!(at(Some((1700.0, 1060.0))), (1500.0, 432.0));
        assert_eq!(at(Some((1900.0, 1060.0))), (1512.0, 432.0), "not past the right edge");
        assert_eq!(at(Some((50.0, 10.0))), (8.0, 8.0), "a bar at the top");
    }

    #[test]
    fn a_second_screen_has_its_own_corner() {
        let p = position((-1280.0, 100.0, 1280.0, 680.0), (400.0, 300.0), Some((-100.0, 790.0)), 8.0);
        assert_eq!((p.x, p.y), (-408.0, 472.0));
    }
}
