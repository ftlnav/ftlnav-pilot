#![cfg_attr(windows, windows_subsystem = "windows")]

use ftlnav_pilot_core::PilotCore;
use std::net::SocketAddr;
use std::path::PathBuf;

#[cfg(windows)]
fn is_pid_alive(pid: u32) -> bool {
    use windows_sys::Win32::Foundation::{CloseHandle, STILL_ACTIVE};
    use windows_sys::Win32::System::Threading::{
        GetExitCodeProcess, OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION,
    };
    unsafe {
        let handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if handle.is_null() {
            return false;
        }
        let mut code: u32 = 0;
        let ok = GetExitCodeProcess(handle, &mut code);
        CloseHandle(handle);
        ok != 0 && code == STILL_ACTIVE as u32
    }
}

#[cfg(not(windows))]
fn is_pid_alive(_pid: u32) -> bool {
    true
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let mut port: u16 = 38196;
    let mut data_dir: Option<PathBuf> = None;
    let mut parent_pid: Option<u32> = None;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--port" => {
                if let Some(v) = args.next() {
                    port = v.parse()?;
                }
            }
            "--data-dir" => {
                if let Some(v) = args.next() {
                    data_dir = Some(PathBuf::from(v));
                }
            }
            "--parent-pid" => {
                if let Some(v) = args.next() {
                    parent_pid = v.parse().ok();
                }
            }
            _ => {}
        }
    }

    let core = PilotCore::open(data_dir)?;
    if let Some(ppid) = parent_pid {
        let stop_core = core.clone();
        tokio::spawn(async move {
            let mut tick = tokio::time::interval(std::time::Duration::from_millis(1000));
            loop {
                tick.tick().await;
                if !is_pid_alive(ppid) {
                    let _ = stop_core.stop_engine().await;
                    std::process::exit(0);
                }
            }
        });
    }

    let bind: SocketAddr = format!("127.0.0.1:{port}").parse()?;
    ftlnav_pilot_core::preview_server::serve(core, bind, None).await
}
