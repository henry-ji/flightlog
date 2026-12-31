#![cfg_attr(all(not(debug_assertions), not(test)), windows_subsystem = "windows")]
mod store;
use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use std::{collections::HashMap, sync::Mutex, time::Duration};
use tauri::{Manager, State};
use store::{Store, LIMIT};

#[tauri::command]
fn read(store: State<Store>, channel: String) -> Result<Option<String>, String> {
    store.read(&channel).map_err(|e| e.to_string())
}

#[tauri::command]
fn write(store: State<Store>, channel: String, text: String) -> Result<(), String> {
    store.write(&channel, &text).map_err(|e| e.to_string())
}

#[derive(serde::Deserialize)]
struct Request {
    url: String,
    method: String,
    #[serde(default)]
    headers: HashMap<String, String>,
    body: Option<String>,
}

#[tauri::command]
async fn request(req: Request) -> Result<Value, String> {
    let client = reqwest::Client::builder().timeout(Duration::from_secs(35))
        .redirect(reqwest::redirect::Policy::none()).build().map_err(|e| e.to_string())?;
    let builder = match (req.method.as_str(), req.url.as_str()) {
        ("POST", "https://c-gw.variflight.com/chat_message/mcp/api") => {
            let mut post = client.post(&req.url);
            for (key, value) in req.headers {
                if matches!(key.to_ascii_lowercase().as_str(),
                    "accept" | "authorization" | "content-type" | "mcp-session-id") {
                    post = post.header(key, value);
                }
            }
            post.body(req.body.unwrap_or_default())
        }
        ("GET", url) if url.strip_prefix("https://images.kiwi.com/airlines/64x64/")
            .and_then(|s| s.strip_suffix(".png"))
            .is_some_and(|s| (2..=3).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_alphanumeric())) =>
            client.get(url),
        _ => return Err("unsupported endpoint".into()),
    };
    let mut response = builder.send().await.map_err(|e| e.to_string())?;
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|e| e.to_string())? {
        if bytes.len() + chunk.len() > LIMIT { return Err("response too large".into()); }
        bytes.extend_from_slice(&chunk);
    }
    let headers: HashMap<_, _> = response.headers().iter()
        .filter_map(|(k,v)| Some((k.as_str(),v.to_str().ok()?))).collect();
    Ok(json!({"status":response.status().as_u16(), "headers":headers, "bodyB64":STANDARD.encode(bytes)}))
}

#[tauri::command]
async fn export_file(name: String, content: String) -> Result<bool, String> {
    let ext = name.rsplit('.').next().unwrap_or("");
    if !matches!(ext, "xlsx" | "json") || !name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'.') {
        return Err("invalid export filename".into());
    }
    let bytes = STANDARD.decode(content).map_err(|e| e.to_string())?;
    let Some(file) = rfd::AsyncFileDialog::new().add_filter(ext, &[ext]).set_file_name(&name)
        .save_file().await else { return Ok(false); };
    store::replace(file.path(), &bytes).map_err(|e| e.to_string())?;
    Ok(true)
}

fn main() {
    tauri::Builder::default()
        .setup(|app| {
            let dir = std::env::var_os("FLIGHTLOG_DATA_DIR").filter(|p| !p.is_empty())
                .map(std::path::PathBuf::from).unwrap_or(app.path().app_local_data_dir()?.join("data"));
            app.manage(Store(dir, Mutex::new(())));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![read, write, request, export_file])
        .run(tauri::generate_context!()).expect("FlightLog startup failed");
}
