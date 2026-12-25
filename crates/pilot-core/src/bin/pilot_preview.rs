use ftlnav_pilot_core::PilotCore;
use std::net::SocketAddr;
use std::path::PathBuf;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let mut port: u16 = 38190;
    let mut data_dir: Option<PathBuf> = None;
    let mut static_dir: Option<PathBuf> = None;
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
            "--static-dir" => {
                if let Some(v) = args.next() {
                    static_dir = Some(PathBuf::from(v));
                }
            }
            _ => {}
        }
    }
    let core = PilotCore::open(data_dir)?;
    let bind: SocketAddr = format!("127.0.0.1:{port}").parse()?;
    eprintln!("FTL Nav Pilot preview server listening on http://{bind}");
    ftlnav_pilot_core::preview_server::serve(core, bind, static_dir).await
}
