//! Mods: the script hook and plugins a VIctory install carries in
//! `%LOCALAPPDATA%\victory\mods`, so that the same folder works here.
//!
//! `ViceHook.dll` is the script hook (Kerosene and every other `.asi` plugin
//! run on it). It waits for the title's image by itself, hooks the title's
//! script tick and loads the `.asi` files beside it, so mapping that one DLL
//! is enough when it is there. Without it, every `.asi` is mapped directly
//! and must find its own way into the game.
//!
//! The title's image is mapped as a real module named
//! `victory-image-<hash>.dll` (see `victory_loader::prepare`), which is the
//! name ViceHook looks for, and it is mapped before the title's entry point
//! runs. Mods are still loaded only once the title draws its first frames:
//! a script hook that wakes up on a title that has not started yet hooks it
//! too early.

#[cfg(any(windows, test))]
use std::path::{Path, PathBuf};

/// The script hook, loaded before the plugins it hosts.
const HOOK: &str = "ViceHook.dll";

/// `VICTORY_MODS=0` (or `off`) turns mods off; `VICTORY_MODS_DIR` names
/// another folder than `%LOCALAPPDATA%\victory\mods`; `VICTORY_MODS_WAIT_MS`
/// bounds the wait for the title's first frame (default 120 s, 0 loads at
/// once).
#[cfg(any(windows, test))]
pub fn enabled() -> bool {
    !matches!(
        std::env::var("VICTORY_MODS").as_deref(),
        Ok("0") | Ok("off")
    )
}

/// The folder mods are read from: `VICTORY_MODS_DIR`, else
/// `%LOCALAPPDATA%\victory\mods` (inside the prefix on Linux). `None` when
/// neither is known.
#[cfg(any(windows, test))]
pub fn dir() -> Option<PathBuf> {
    if let Some(dir) = std::env::var_os("VICTORY_MODS_DIR").filter(|v| !v.is_empty()) {
        return Some(PathBuf::from(dir));
    }
    let base = std::env::var_os("LOCALAPPDATA").filter(|v| !v.is_empty())?;
    Some(PathBuf::from(base).join("victory").join("mods"))
}

/// What `dir` holds, in the order it is loaded: the script hook alone when
/// there is one (it loads the `.asi` files itself), else every `.asi` file,
/// by name. Empty when there is nothing to load.
#[cfg(any(windows, test))]
pub fn candidates(dir: &Path) -> Vec<PathBuf> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut asi = Vec::new();
    let mut hook = None;
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        if name.eq_ignore_ascii_case(HOOK) {
            hook = Some(path);
        } else if name.to_ascii_lowercase().ends_with(".asi") {
            asi.push(path);
        }
    }
    match hook {
        Some(hook) => vec![hook],
        None => {
            asi.sort_by_key(|p| p.file_name().map(|n| n.to_ascii_lowercase()));
            asi
        }
    }
}

/// Nothing to map off Windows: the plugins are native DLLs, and the loader
/// under the title is this process's own.
#[cfg(not(windows))]
pub fn start() {}

/// Loads the mods `dir` holds, once the title is running (see `run`).
#[cfg(windows)]
pub fn start() {
    if !enabled() {
        return;
    }
    let Some(dir) = dir() else {
        return;
    };
    let wait = std::env::var("VICTORY_MODS_WAIT_MS")
        .ok()
        .and_then(|v| v.trim().parse().ok())
        .unwrap_or(120_000);
    let _ = std::thread::Builder::new()
        .name("victory-mods".into())
        .spawn(move || {
            let mut waited = 0;
            while victory_hle::frames_begun() == 0 && waited < wait {
                std::thread::sleep(std::time::Duration::from_millis(100));
                waited += 100;
            }
            if wait > 0 && waited >= wait {
                println!(
                    "mods           the title drew no frame in {wait} ms; loading {} anyway",
                    dir.display()
                );
            }
            load(&dir);
        });
}

/// Maps every mod `dir` holds, in `candidates` order, and says what became
/// of each. A mod that does not load is a warning, never a run that stops.
#[cfg(windows)]
fn load(dir: &Path) {
    let files = candidates(dir);
    if files.is_empty() {
        if std::env::var_os("VICTORY_MODS_DIR").is_some() || dir.is_dir() {
            println!("mods           none in {}", dir.display());
        }
        return;
    }
    let hook = files
        .first()
        .is_some_and(|p| p.file_name().is_some_and(|n| n.eq_ignore_ascii_case(HOOK)));
    let mut loaded = 0;
    for file in &files {
        let name = file.file_name().map_or_else(
            || file.display().to_string(),
            |n| n.to_string_lossy().into_owned(),
        );
        match map(file) {
            Ok(()) => {
                loaded += 1;
                println!("mods           {name} loaded");
            }
            Err(why) => eprintln!("VIctory: mod {name} did not load: {why}"),
        }
    }
    if loaded > 0 {
        let from = dir.display();
        println!(
            "mods           {loaded} of {} from {from}{}",
            files.len(),
            if hook {
                " (the script hook loads the .asi plugins itself)"
            } else {
                ""
            }
        );
    }
}

/// Maps one DLL module, searching its own folder and the system's for the
/// DLLs it imports, and keeps it mapped for the rest of the run.
#[cfg(windows)]
fn map(file: &Path) -> Result<(), String> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::System::LibraryLoader::{
        LOAD_LIBRARY_SEARCH_DEFAULT_DIRS, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR, LoadLibraryExW,
    };
    let wide: Vec<u16> = file.as_os_str().encode_wide().chain(Some(0)).collect();
    // SAFETY: `wide` is a NUL-terminated path to a file we looked up; the
    // mapping stays for the run (nothing frees it).
    let module = unsafe {
        LoadLibraryExW(
            wide.as_ptr(),
            std::ptr::null_mut(),
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS,
        )
    };
    if module.is_null() {
        return Err(format!("{}", std::io::Error::last_os_error()));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn touch(dir: &Path, name: &str) -> PathBuf {
        let path = dir.join(name);
        std::fs::write(&path, b"").unwrap();
        path
    }

    #[test]
    fn the_hook_alone_when_there_is_one() {
        let dir = tempfile::tempdir().unwrap();
        touch(dir.path(), "Kerosene.asi");
        let hook = touch(dir.path(), "ViceHook.dll");
        touch(dir.path(), "ViceMenu.asi");
        assert_eq!(candidates(dir.path()), vec![hook]);
    }

    #[test]
    fn the_asi_files_by_name_without_the_hook() {
        let dir = tempfile::tempdir().unwrap();
        let b = touch(dir.path(), "b.asi");
        let a = touch(dir.path(), "A.asi");
        touch(dir.path(), "readme.txt");
        std::fs::create_dir(dir.path().join("folder.asi")).unwrap();
        assert_eq!(candidates(dir.path()), vec![a, b]);
    }

    #[test]
    fn the_hook_is_found_whatever_its_case() {
        let dir = tempfile::tempdir().unwrap();
        let hook = touch(dir.path(), "vicehook.DLL");
        touch(dir.path(), "Kerosene.asi");
        assert_eq!(candidates(dir.path()), vec![hook]);
    }

    #[test]
    fn a_missing_folder_has_nothing_to_load() {
        assert!(candidates(Path::new("no-such-folder-anywhere")).is_empty());
    }
}
