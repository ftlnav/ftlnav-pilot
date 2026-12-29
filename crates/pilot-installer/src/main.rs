#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

use anyhow::{Context, Result, anyhow, bail};
use sha2::{Digest, Sha256};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};

const APP_NAME: &str = "FTL Nav Pilot";
const APP_VERSION: &str = env!("CARGO_PKG_VERSION");
const PUBLISHER: &str = "FTL Navigation";
const UNINSTALL_KEY_SUBPATH: &str =
    r"Software\Microsoft\Windows\CurrentVersion\Uninstall\FTLNavPilot";

static EMBEDDED_PAYLOAD: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/embedded_payload.zip"));
static EMBEDDED_SHA256: &str =
    include_str!(concat!(env!("OUT_DIR"), "/embedded_payload_sha256.txt"));

#[derive(Debug, Default)]
struct CliArgs {
    silent: bool,
    uninstall: bool,
    purge_data: bool,
    no_shortcuts: bool,
    force: bool,
    install_dir: Option<PathBuf>,
    payload_zip: Option<PathBuf>,
    expected_sha256: Option<String>,
}

fn parse_args<I: IntoIterator<Item = String>>(iter: I) -> Result<CliArgs> {
    let mut args = CliArgs::default();
    let mut it = iter.into_iter().skip(1);
    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--silent" | "/S" | "/SILENT" => args.silent = true,
            "--uninstall" | "/UNINSTALL" => args.uninstall = true,
            "--purge-data" => args.purge_data = true,
            "--no-shortcuts" => args.no_shortcuts = true,
            "--force" => args.force = true,
            "--install-dir" => {
                let p = it.next().ok_or_else(|| anyhow!("--install-dir requires a path"))?;
                args.install_dir = Some(PathBuf::from(p));
            }
            "--payload" => {
                let p = it.next().ok_or_else(|| anyhow!("--payload requires a zip path"))?;
                args.payload_zip = Some(PathBuf::from(p));
            }
            "--expected-sha256" => {
                let s = it
                    .next()
                    .ok_or_else(|| anyhow!("--expected-sha256 requires a hex digest"))?;
                args.expected_sha256 = Some(s);
            }
            other => bail!("unknown argument: {other}"),
        }
    }
    Ok(args)
}

fn default_install_dir() -> Result<PathBuf> {
    let local = env::var("LOCALAPPDATA")
        .or_else(|_| env::var("HOME").map(|h| format!("{h}/.local/share")))
        .context("cannot resolve LOCALAPPDATA")?;
    Ok(PathBuf::from(local).join("Programs").join("FTLNavPilot"))
}

fn user_data_dir() -> Option<PathBuf> {
    env::var("LOCALAPPDATA")
        .ok()
        .map(|local| PathBuf::from(local).join("FTLNavPilot"))
}

fn verify_sha256_bytes(bytes: &[u8], expected_hex: &str) -> bool {
    let expected = expected_hex.trim();
    if expected.is_empty() {
        return true;
    }
    let actual = hex::encode(Sha256::digest(bytes));
    actual.eq_ignore_ascii_case(expected)
}

#[cfg(windows)]
mod win {
    use super::*;
    use std::os::windows::ffi::OsStrExt;
    use std::os::windows::process::CommandExt;
    use std::process::Command;
    use windows_sys::Win32::System::Registry::{
        HKEY, HKEY_CURRENT_USER, REG_DWORD, REG_SZ, RegCloseKey, RegCreateKeyW,
        RegDeleteTreeW, RegSetValueExW,
    };
    use windows_sys::Win32::UI::Shell::{SHCNE_ASSOCCHANGED, SHCNF_IDLIST, SHChangeNotify};
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        IDYES, MB_ICONERROR, MB_ICONINFORMATION, MB_ICONQUESTION, MB_OK, MB_YESNO, MessageBoxW,
    };

    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    fn wide(s: &str) -> Vec<u16> {
        std::ffi::OsStr::new(s)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect()
    }

    pub fn msg_info(title: &str, body: &str) {
        let t = wide(title);
        let b = wide(body);
        unsafe {
            MessageBoxW(std::ptr::null_mut(), b.as_ptr(), t.as_ptr(), MB_OK | MB_ICONINFORMATION);
        }
    }

    pub fn msg_error(title: &str, body: &str) {
        let t = wide(title);
        let b = wide(body);
        unsafe {
            MessageBoxW(std::ptr::null_mut(), b.as_ptr(), t.as_ptr(), MB_OK | MB_ICONERROR);
        }
    }

    pub fn msg_confirm(title: &str, body: &str) -> bool {
        let t = wide(title);
        let b = wide(body);
        let res = unsafe {
            MessageBoxW(
                std::ptr::null_mut(),
                b.as_ptr(),
                t.as_ptr(),
                MB_YESNO | MB_ICONQUESTION,
            )
        };
        res == IDYES
    }

    pub fn is_process_running(image_name: &str) -> bool {
        Command::new("tasklist")
            .args(["/FI", &format!("IMAGENAME eq {image_name}"), "/NH"])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .map(|o| String::from_utf8_lossy(&o.stdout).to_ascii_lowercase().contains(&image_name.to_ascii_lowercase()))
            .unwrap_or(false)
    }

    pub fn stop_pilot_gui_if_idle() {
        let _ = Command::new("taskkill")
            .args(["/IM", "ftlnav-pilot.exe", "/T", "/F"])
            .creation_flags(CREATE_NO_WINDOW)
            .output();
    }

    pub fn extract_zip_to(zip_path: &Path, dest: &Path) -> Result<()> {
        fs::create_dir_all(dest).with_context(|| format!("create {}", dest.display()))?;
        let out = Command::new("tar.exe")
            .args(["-xf", &zip_path.to_string_lossy(), "-C", &dest.to_string_lossy()])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .context("failed to launch Windows built-in tar.exe")?;
        if !out.status.success() {
            bail!(
                "tar.exe extraction failed: {}",
                String::from_utf8_lossy(&out.stderr)
            );
        }
        Ok(())
    }

    fn reg_set_sz(hkey: HKEY, name: &str, value: &str) -> Result<()> {
        let n = wide(name);
        let v = wide(value);
        let rc = unsafe {
            RegSetValueExW(
                hkey,
                n.as_ptr(),
                0,
                REG_SZ,
                v.as_ptr() as *const u8,
                (v.len() * 2) as u32,
            )
        };
        if rc != 0 {
            bail!("RegSetValueExW({name}) failed with {rc}");
        }
        Ok(())
    }

    fn reg_set_dword(hkey: HKEY, name: &str, value: u32) -> Result<()> {
        let n = wide(name);
        let bytes = value.to_le_bytes();
        let rc = unsafe {
            RegSetValueExW(
                hkey,
                n.as_ptr(),
                0,
                REG_DWORD,
                bytes.as_ptr(),
                bytes.len() as u32,
            )
        };
        if rc != 0 {
            bail!("RegSetValueExW({name}) failed with {rc}");
        }
        Ok(())
    }

    pub fn register_uninstall_entry(install_dir: &Path, estimated_kb: u32) -> Result<()> {
        let sub = wide(UNINSTALL_KEY_SUBPATH);
        let mut hkey: HKEY = std::ptr::null_mut();
        let rc = unsafe { RegCreateKeyW(HKEY_CURRENT_USER, sub.as_ptr(), &mut hkey) };
        if rc != 0 {
            bail!("RegCreateKeyW failed with {rc}");
        }
        let exe = install_dir.join("ftlnav-pilot.exe");
        let uninst = install_dir.join("uninstall.exe");
        let res = (|| {
            reg_set_sz(hkey, "DisplayName", APP_NAME)?;
            reg_set_sz(hkey, "DisplayVersion", APP_VERSION)?;
            reg_set_sz(hkey, "Publisher", PUBLISHER)?;
            reg_set_sz(hkey, "InstallLocation", &install_dir.to_string_lossy())?;
            reg_set_sz(hkey, "DisplayIcon", &format!("{},0", exe.to_string_lossy()))?;
            reg_set_sz(
                hkey,
                "UninstallString",
                &format!("\"{}\" --uninstall --install-dir \"{}\"", uninst.to_string_lossy(), install_dir.to_string_lossy()),
            )?;
            reg_set_sz(
                hkey,
                "QuietUninstallString",
                &format!("\"{}\" --uninstall --silent --install-dir \"{}\"", uninst.to_string_lossy(), install_dir.to_string_lossy()),
            )?;
            reg_set_dword(hkey, "EstimatedSize", estimated_kb)?;
            reg_set_dword(hkey, "NoModify", 1)?;
            reg_set_dword(hkey, "NoRepair", 1)?;
            Ok(())
        })();
        unsafe {
            RegCloseKey(hkey);
        }
        res
    }

    pub fn unregister_uninstall_entry() {
        let sub = wide(UNINSTALL_KEY_SUBPATH);
        unsafe {
            RegDeleteTreeW(HKEY_CURRENT_USER, sub.as_ptr());
        }
    }

    fn shortcut_paths() -> Vec<PathBuf> {
        let mut list = Vec::new();
        if let Ok(appdata) = env::var("APPDATA") {
            list.push(
                PathBuf::from(appdata)
                    .join("Microsoft")
                    .join("Windows")
                    .join("Start Menu")
                    .join("Programs")
                    .join("FTL Nav Pilot.lnk"),
            );
        }
        if let Ok(profile) = env::var("USERPROFILE") {
            list.push(PathBuf::from(profile).join("Desktop").join("FTL Nav Pilot.lnk"));
        }
        list
    }

    pub fn create_shortcuts(install_dir: &Path) -> Result<()> {
        let exe = install_dir.join("ftlnav-pilot.exe");
        let exe_s = exe.to_string_lossy().replace('\'', "''");
        let dir_s = install_dir.to_string_lossy().replace('\'', "''");
        for lnk in shortcut_paths() {
            if let Some(parent) = lnk.parent() {
                let _ = fs::create_dir_all(parent);
            }
            let lnk_s = lnk.to_string_lossy().replace('\'', "''");
            let ps = format!(
                "$ws = New-Object -ComObject WScript.Shell; \
                 $s = $ws.CreateShortcut('{lnk_s}'); \
                 $s.TargetPath = '{exe_s}'; \
                 $s.WorkingDirectory = '{dir_s}'; \
                 $s.IconLocation = '{exe_s},0'; \
                 $s.Description = 'FTL Nav Pilot - Native Flutter Client'; \
                 $s.Save()"
            );
            let _ = Command::new("powershell.exe")
                .args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", &ps])
                .creation_flags(CREATE_NO_WINDOW)
                .output();
        }
        unsafe {
            SHChangeNotify(SHCNE_ASSOCCHANGED as i32, SHCNF_IDLIST, std::ptr::null(), std::ptr::null());
        }
        Ok(())
    }

    pub fn remove_shortcuts() {
        for lnk in shortcut_paths() {
            let _ = fs::remove_file(lnk);
        }
        unsafe {
            SHChangeNotify(SHCNE_ASSOCCHANGED as i32, SHCNF_IDLIST, std::ptr::null(), std::ptr::null());
        }
    }

    pub fn schedule_self_cleanup(install_dir: &Path) {
        let dir_s = install_dir.to_string_lossy();
        let _ = Command::new("cmd.exe")
            .args([
                "/C",
                &format!("ping 127.0.0.1 -n 2 >nul & rmdir /S /Q \"{dir_s}\""),
            ])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn();
    }
}

fn dir_size_kb(path: &Path) -> u32 {
    fn walk(p: &Path) -> u64 {
        let mut total = 0u64;
        if let Ok(rd) = fs::read_dir(p) {
            for e in rd.flatten() {
                let ep = e.path();
                if ep.is_dir() {
                    total = total.saturating_add(walk(&ep));
                } else if let Ok(m) = e.metadata() {
                    total = total.saturating_add(m.len());
                }
            }
        }
        total
    }
    (walk(path) / 1024).min(u32::MAX as u64) as u32
}

#[cfg(windows)]
fn run_install(args: &CliArgs) -> Result<()> {
    let install_dir = match &args.install_dir {
        Some(p) => p.clone(),
        None => default_install_dir()?,
    };

    if !args.silent {
        let ok = win::msg_confirm(
            &format!("{APP_NAME} v{APP_VERSION} 安装向导"),
            &format!(
                "即将安装 / 无损升级 {APP_NAME} v{APP_VERSION}：\n\n\
                 安装目录：{}\n\
                 用户数据目录（自动保留，不会覆盖）：{}\n\n\
                 确认继续安装吗？",
                install_dir.display(),
                user_data_dir()
                    .map(|p| p.display().to_string())
                    .unwrap_or_else(|| "%LOCALAPPDATA%\\FTLNavPilot".into()),
            ),
        );
        if !ok {
            return Ok(());
        }
    }

    if !args.force && win::is_process_running("mihomo.exe") {
        let msg = "检测到代理内核 mihomo.exe 正在运行。为避免中断现有代理通道，请先停止内核后再升级，或使用 --force 覆盖安装。";
        if !args.silent {
            win::msg_error(&format!("{APP_NAME} 安装中止"), msg);
        }
        bail!("{msg}");
    }

    if win::is_process_running("ftlnav-pilot.exe") {
        win::stop_pilot_gui_if_idle();
        std::thread::sleep(std::time::Duration::from_millis(500));
    }

    // Resolve payload zip (either external --payload or embedded self-extracting payload)
    let tmp_zip = env::temp_dir().join(format!("ftlnav-pilot-setup-{}.zip", std::process::id()));
    let cleanup_tmp: bool;
    let payload_path: PathBuf;

    if let Some(ext) = &args.payload_zip {
        let bytes = fs::read(ext).with_context(|| format!("read payload {}", ext.display()))?;
        if let Some(expected) = &args.expected_sha256 {
            if !verify_sha256_bytes(&bytes, expected) {
                bail!("payload SHA-256 verification failed");
            }
        }
        payload_path = ext.clone();
        cleanup_tmp = false;
    } else {
        if EMBEDDED_PAYLOAD.is_empty() {
            bail!("this installer binary was built without an embedded release payload; pass --payload <zip>");
        }
        if !verify_sha256_bytes(EMBEDDED_PAYLOAD, EMBEDDED_SHA256) {
            bail!("embedded payload SHA-256 integrity check failed");
        }
        fs::write(&tmp_zip, EMBEDDED_PAYLOAD).context("stage embedded payload zip")?;
        payload_path = tmp_zip.clone();
        cleanup_tmp = true;
    }

    let extract_res = win::extract_zip_to(&payload_path, &install_dir);
    if cleanup_tmp {
        let _ = fs::remove_file(&tmp_zip);
    }
    extract_res?;

    // Copy self as uninstaller inside install_dir
    if let Ok(cur_exe) = env::current_exe() {
        let target_uninst = install_dir.join("uninstall.exe");
        if cur_exe != target_uninst {
            let _ = fs::copy(&cur_exe, &target_uninst);
        }
    }

    let kb = dir_size_kb(&install_dir);
    win::register_uninstall_entry(&install_dir, kb)?;
    if !args.no_shortcuts {
        win::create_shortcuts(&install_dir)?;
    }

    if !args.silent {
        win::msg_info(
            &format!("{APP_NAME} v{APP_VERSION} 安装完成"),
            &format!(
                "{APP_NAME} v{APP_VERSION} 已成功安装到：\n{}\n\n\
                 • 已注册到 Windows「应用和功能」并支持标准卸载\n\
                 • 已保留您原有的配对密钥、订阅、磁贴布局与流量账本数据",
                install_dir.display()
            ),
        );
    }
    Ok(())
}

#[cfg(windows)]
fn run_uninstall(args: &CliArgs) -> Result<()> {
    let install_dir = match &args.install_dir {
        Some(p) => p.clone(),
        None => default_install_dir()?,
    };

    if !args.silent {
        let ok = win::msg_confirm(
            &format!("卸载 {APP_NAME}"),
            &format!(
                "确定要卸载 {APP_NAME} 吗？\n\n\
                 将移除程序目录：{}\n\
                 您的用户配置与订阅数据目录将被保留（除非指定 --purge-data）。",
                install_dir.display()
            ),
        );
        if !ok {
            return Ok(());
        }
    }

    if win::is_process_running("ftlnav-pilot.exe") {
        win::stop_pilot_gui_if_idle();
        std::thread::sleep(std::time::Duration::from_millis(400));
    }

    win::remove_shortcuts();
    win::unregister_uninstall_entry();

    if args.purge_data {
        if let Some(ud) = user_data_dir() {
            let _ = fs::remove_dir_all(ud);
        }
    }

    if install_dir.exists() {
        let cur_exe = env::current_exe().ok();
        let running_from_inside = cur_exe
            .as_ref()
            .map(|p| p.starts_with(&install_dir))
            .unwrap_or(false);
        if running_from_inside {
            win::schedule_self_cleanup(&install_dir);
        } else {
            let _ = fs::remove_dir_all(&install_dir);
        }
    }

    if !args.silent {
        win::msg_info(
            &format!("{APP_NAME} 已卸载"),
            "程序文件、快捷方式及系统卸载项已清理完毕。",
        );
    }
    Ok(())
}

fn main() {
    let args = match parse_args(env::args()) {
        Ok(a) => a,
        Err(e) => {
            #[cfg(windows)]
            win::msg_error(&format!("{APP_NAME} 参数错误"), &format!("{e:#}"));
            #[cfg(not(windows))]
            eprintln!("error: {e:#}");
            std::process::exit(2);
        }
    };

    #[cfg(windows)]
    let res = if args.uninstall {
        run_uninstall(&args)
    } else {
        run_install(&args)
    };

    #[cfg(not(windows))]
    let res: Result<()> = Err(anyhow!("ftlnav-pilot-setup only runs on Windows"));

    if let Err(e) = res {
        #[cfg(windows)]
        if !args.silent {
            win::msg_error(&format!("{APP_NAME} 安装失败"), &format!("{e:#}"));
        }
        eprintln!("error: {e:#}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_installer_cli_flags_and_verifies_sha256() {
        let parsed = parse_args([
            "setup.exe".into(),
            "--silent".into(),
            "--install-dir".into(),
            "C:\\Temp\\Pilot".into(),
            "--no-shortcuts".into(),
        ])
        .unwrap();
        assert!(parsed.silent);
        assert!(parsed.no_shortcuts);
        assert!(!parsed.uninstall);
        assert_eq!(parsed.install_dir.unwrap(), PathBuf::from("C:\\Temp\\Pilot"));

        let data = b"ftlnav-pilot-0.3.0-beta.1";
        let digest = hex::encode(Sha256::digest(data));
        assert!(verify_sha256_bytes(data, &digest));
        assert!(!verify_sha256_bytes(data, "0000"));
    }
}
