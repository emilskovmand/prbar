//! What differs between Windows, where everything runs inside WSL, and Linux.

use std::{path::Path, process::Command};

#[cfg(windows)]
mod system {
    use super::*;
    use std::os::windows::process::CommandExt;

    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    const CREATE_NEW_CONSOLE: u32 = 0x0000_0010;

    fn wsl(distribution: Option<&str>) -> Command {
        let mut command = Command::new("wsl.exe");
        // Without this WSL writes its own messages as UTF-16.
        command.env("WSL_UTF8", "1");
        if let Some(name) = distribution {
            command.args(["--distribution", name]);
        }
        command
    }

    /// The Linux prbar that comes with the app, run inside WSL.
    pub fn engine(binary: &Path, distribution: Option<&str>) -> Result<Command, String> {
        let path = binary.to_string_lossy();
        // Tauri gives its folders as "\\?\C:\…", which WSL doesn't know.
        let path = path.strip_prefix(r"\\?\").unwrap_or(&path).replace('\\', "/");
        let output = wsl(distribution)
            .args(["--exec", "wslpath", "-a", &path])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .map_err(|e| explain(&e.to_string()))?;
        let said = |bytes: &[u8]| String::from_utf8_lossy(bytes).trim().to_owned();
        if !output.status.success() {
            let message = [said(&output.stderr), said(&output.stdout)].into_iter().find(|text| !text.is_empty());
            return Err(explain(&message.unwrap_or_else(|| "WSL didn't start".into())));
        }
        let mut command = wsl(distribution);
        command.args(["--exec", &said(&output.stdout)]).creation_flags(CREATE_NO_WINDOW);
        Ok(command)
    }

    pub fn explain(message: &str) -> String {
        let lower = message.to_lowercase();
        if lower.contains("program not found")
            || lower.contains("not installed")
            || lower.contains("no installed distributions")
        {
            return "WSL isn't set up. PRBar shows the agents that run in WSL; `wsl --install` sets it up.".into();
        }
        message.into()
    }

    /// The installed distributions, WSL's default first.
    pub fn distributions() -> Vec<String> {
        let output = wsl(None).args(["--list", "--quiet"]).creation_flags(CREATE_NO_WINDOW).output();
        let Ok(output) = output else { return vec![] };
        if !output.status.success() {
            return vec![];
        }
        String::from_utf8_lossy(&output.stdout)
            .lines()
            .map(|line| line.trim().to_owned())
            // Docker Desktop's own, which nobody works in.
            .filter(|name| !name.is_empty() && !name.starts_with("docker-desktop"))
            .collect()
    }

    pub fn resume(distribution: Option<&str>, session: &str, folder: &str) -> Result<(), String> {
        wsl(distribution)
            .args(["--cd", folder, "--exec", "sh", "-c", &super::resume_script(session)])
            .creation_flags(CREATE_NEW_CONSOLE)
            .spawn()
            .map(|_| ())
            .map_err(|e| explain(&e.to_string()))
    }
}

#[cfg(not(windows))]
mod system {
    use super::*;

    pub fn engine(binary: &Path, _: Option<&str>) -> Result<Command, String> {
        Ok(Command::new(binary))
    }

    pub fn explain(message: &str) -> String {
        message.into()
    }

    pub fn distributions() -> Vec<String> {
        vec![]
    }

    pub fn resume(_: Option<&str>, session: &str, folder: &str) -> Result<(), String> {
        let terminals = [("x-terminal-emulator", "-e"), ("gnome-terminal", "--"), ("konsole", "-e"), ("xterm", "-e")];
        for (terminal, run) in terminals {
            let script = super::resume_script(session);
            if Command::new(terminal).args([run, "sh", "-c", &script]).current_dir(folder).spawn().is_ok() {
                return Ok(());
            }
        }
        Err("No terminal to resume it in was found".into())
    }
}

/// Through your own shell with its settings read, which is often what makes `claude` available.
fn resume_script(session: &str) -> String {
    format!(r#"exec "${{SHELL:-bash}}" -lic 'claude --resume {session}'"#)
}

pub use system::*;
