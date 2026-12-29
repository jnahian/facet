//! C interface of the Prism core for the native macOS app (`mac/`).
//!
//! The same shape as the Tauri shell's `invoke` + `core` event: a command is a name with JSON
//! arguments and a JSON answer, and every [`CoreEvent`] reaches the app as JSON. Commands are
//! added here as the Swift UI grows to need them (`app/src-tauri/src/commands.rs` is the list).

use prism_core::events::{BatchEntry, CaptureSource, CoreEvent};
use prism_core::manager::{
    BatchDecision, CaptureDecision, Core, CoreOptions, NewItem, VideoDecision,
};
use serde::de::DeserializeOwned;
use serde_json::{Value, json};
use std::ffi::{CStr, CString, c_char};
use std::sync::OnceLock;
use tokio::sync::broadcast::error::RecvError;

struct App {
    rt: tokio::runtime::Runtime,
    core: Core,
}

static APP: OnceLock<App> = OnceLock::new();

/// JSON never holds a raw NUL, so this cannot fail for serialized values.
fn c_string(s: String) -> *mut c_char {
    CString::new(s).unwrap_or_default().into_raw()
}

/// Start the core and send its events to `on_event` (JSON, valid only during the call, on a
/// runtime thread). Returns null, or an error message to free with [`prism_free`].
#[unsafe(no_mangle)]
pub extern "C" fn prism_start(on_event: extern "C" fn(*const c_char)) -> *mut c_char {
    if APP.get().is_some() {
        return std::ptr::null_mut();
    }
    let rt = match tokio::runtime::Runtime::new() {
        Ok(rt) => rt,
        Err(e) => return c_string(e.to_string()),
    };
    let core = match rt.block_on(Core::start(CoreOptions::default())) {
        Ok(core) => core,
        Err(e) => return c_string(format!("{e:#}")),
    };
    {
        let _rt = rt.enter();
        core.arm_wake_timers();
    }
    let mut rx = core.subscribe();
    let c = core.clone();
    rt.spawn(async move {
        loop {
            let event = match rx.recv().await {
                Ok(e) => e,
                // The app missed events: it gets the whole list again.
                Err(RecvError::Lagged(_)) => CoreEvent::ItemsAdded(c.bootstrap().items),
                Err(RecvError::Closed) => break,
            };
            if let Ok(s) = serde_json::to_string(&event) {
                let s = CString::new(s).unwrap_or_default();
                on_event(s.as_ptr());
            }
        }
    });
    let _ = APP.set(App { rt, core });
    std::ptr::null_mut()
}

/// Run a command. Blocks until it is done, so not for the main thread. Returns
/// `{"ok": value}` or `{"err": "message"}`, to free with [`prism_free`].
///
/// # Safety
/// `cmd` and `args` are NUL-terminated UTF-8 strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn prism_invoke(cmd: *const c_char, args: *const c_char) -> *mut c_char {
    let cmd = unsafe { CStr::from_ptr(cmd) }.to_string_lossy();
    let args = unsafe { CStr::from_ptr(args) }.to_string_lossy();
    let result = match (APP.get(), serde_json::from_str::<Value>(&args)) {
        (None, _) => Err("Prism is not running".to_string()),
        (_, Err(e)) => Err(e.to_string()),
        // A panic in the core (a torrent file librqbit can't take) fails the command, as in the
        // Tauri shell, instead of unwinding into Swift, which aborts the app.
        (Some(app), Ok(args)) => {
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| invoke(app, &cmd, &args)))
                .unwrap_or_else(|_| Err(format!("{cmd} failed unexpectedly")))
        }
    };
    c_string(
        match result {
            Ok(v) => json!({ "ok": v }),
            Err(e) => json!({ "err": e }),
        }
        .to_string(),
    )
}

/// # Safety
/// `s` came from [`prism_start`] or [`prism_invoke`] and is freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn prism_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

/// Stop the downloads and save their state, before the app exits.
#[unsafe(no_mangle)]
pub extern "C" fn prism_shutdown() {
    let Some(app) = APP.get() else { return };
    app.rt.block_on(async {
        // "Continue downloads when Prism starts": remember what is running.
        if app.core.settings().downloads.continue_on_start {
            app.core.shutdown_for_restart().await;
        } else {
            app.core.shutdown().await;
        }
    });
}

fn arg<T: DeserializeOwned>(args: &Value, key: &str) -> Result<T, String> {
    serde_json::from_value(args[key].clone()).map_err(|e| format!("{key}: {e}"))
}

fn ok<T: serde::Serialize>(v: T) -> Result<Value, String> {
    serde_json::to_value(v).map_err(|e| e.to_string())
}

// A command with nothing to answer answers null: `ok(())`.
#[allow(clippy::unit_arg)]
fn invoke(app: &App, cmd: &str, a: &Value) -> Result<Value, String> {
    let core = &app.core;
    let err = |e: anyhow::Error| format!("{e:#}");
    let _rt = app.rt.enter();
    match cmd {
        "bootstrap" => ok(core.bootstrap()),
        // Read before the first window shows ("Start without the window").
        "settings" => ok(core.settings()),
        // Opens the "Download File" dialog for an address typed or pasted by the user.
        "add_url" => {
            let url = arg::<String>(a, "url")?.trim().to_string();
            if url.is_empty() {
                return Err("Enter an address".into());
            }
            if !(url.contains("://") || url.starts_with("magnet:")) {
                return Err(
                    "The address must start with http://, https://, ftp:// or magnet:".into(),
                );
            }
            let n = NewItem {
                url,
                ..Default::default()
            };
            ok(core.capture(n, CaptureSource::Manual))
        }
        "confirm_capture" => {
            let decision: CaptureDecision = arg(a, "decision")?;
            ok(core.confirm_capture(decision).map_err(err)?)
        }
        "cancel_capture" => ok(core.cancel_capture(&arg::<String>(a, "id")?)),
        // "What's inside" a ZIP in the Download File sheet. Errors are codes (`zip:noRanges`, …).
        "zip_contents" => ok(app
            .rt
            .block_on(core.zip_contents(&arg::<String>(a, "id")?))
            .map_err(|e| e.to_string())?),
        // Downloads one file of that ZIP into `dir`; answers where it was saved.
        "extract_zip_file" => ok(app
            .rt
            .block_on(core.extract_zip_file(
                &arg::<String>(a, "id")?,
                arg(a, "index")?,
                &arg::<std::path::PathBuf>(a, "dir")?,
            ))
            .map_err(|e| e.to_string())?),
        "cancel_zip_file" => ok(core.cancel_zip_file(&arg::<String>(a, "id")?, arg(a, "index")?)),
        // Asks the server again, with the name and password typed in the sheet.
        "reprobe_capture" => ok(core.reprobe_capture(
            &arg::<String>(a, "id")?,
            arg(a, "username")?,
            arg(a, "password")?,
        )),
        // Several links to choose from: the core asks for the sheet itself (`batchRequested`).
        // A range in the address, as in `photo-[001-120].jpg`:
        "batch_from_pattern" => ok(core
            .batch_from_pattern(&arg::<String>(a, "pattern")?)
            .map_err(err)?),
        // Every address found in the text:
        "batch_from_text" => {
            let entries: Vec<BatchEntry> = arg::<String>(a, "text")?
                .split_whitespace()
                .filter(|t| t.contains("://") || t.starts_with("magnet:"))
                .map(|url| BatchEntry {
                    url: url.to_string(),
                    ..Default::default()
                })
                .collect();
            if entries.is_empty() {
                return Err("No addresses found".into());
            }
            ok(core.open_batch("Links from text".into(), None, entries))
        }
        // What a range makes, for the New Download sheet to show before the list is asked for.
        "expand_pattern" => {
            let urls = prism_engine::util::expand_batch_pattern(&arg::<String>(a, "pattern")?)
                .map_err(|e| e.to_string())?;
            ok(json!({"count": urls.len(), "first": urls.first(), "last": urls.last()}))
        }
        "confirm_batch" => {
            let decision: BatchDecision = arg(a, "decision")?;
            ok(core.confirm_batch(decision).map_err(err)?.len())
        }
        "cancel_batch" => ok(core.cancel_batch(&arg::<String>(a, "id")?)),
        // Formats of a video page; yt-dlp is downloaded first if there is none (`toolsProgress`).
        "probe_video" => ok(app
            .rt
            .block_on(core.probe_video_for_window(&arg::<String>(a, "url")?))
            .map_err(err)?),
        "confirm_video" => {
            let decision: VideoDecision = arg(a, "decision")?;
            ok(core.confirm_video(decision).map_err(err)?.len())
        }
        "cancel_video" => ok(core.cancel_video(&arg::<String>(a, "id")?)),
        "video_file_exists" => ok(core.video_file_exists(
            arg(a, "saveDir")?,
            &arg::<String>(a, "fileName")?,
            arg(a, "audio")?,
        )),
        // A torrent's name and files; a magnet link waits for its metadata from peers.
        "inspect_torrent" => ok(app
            .rt
            .block_on(core.inspect_torrent(arg(a, "source")?))
            .map_err(err)?),
        "add_torrent" => ok(core
            .add_torrent(
                arg(a, "source")?,
                arg(a, "name")?,
                arg(a, "size")?,
                arg(a, "onlyFiles")?,
                arg(a, "saveDir")?,
                arg(a, "category")?,
                arg(a, "mode")?,
            )
            .map_err(err)?),
        // "Choose Files…" for a torrent in the list: its files and the ones it downloads.
        "torrent_files" => {
            let (meta, selected) = app
                .rt
                .block_on(core.torrent_files(&arg::<String>(a, "id")?))
                .map_err(err)?;
            ok(json!({ "meta": meta, "selected": selected }))
        }
        "set_torrent_files" => ok(app
            .rt
            .block_on(core.set_torrent_files(&arg::<String>(a, "id")?, arg(a, "files")?))
            .map_err(err)?),
        // Hugging Face models: the errors are codes the sheet explains (`hf:needsToken`, ...).
        "hf_context" => ok(core.hf_context()),
        "hf_repo" => ok(app
            .rt
            .block_on(core.hf_repo(&arg::<String>(a, "input")?))
            .map_err(err)?),
        "hf_search" => ok(app
            .rt
            .block_on(core.hf_search(&arg::<String>(a, "query")?))
            .map_err(err)?),
        "hf_present" => {
            let p = &a["args"];
            ok(core.hf_present(
                arg(p, "kind")?,
                &arg::<String>(p, "id")?,
                &arg::<String>(p, "sha")?,
                &arg::<std::path::PathBuf>(p, "folder")?,
                &arg::<Vec<prism_core::huggingface::RepoFile>>(p, "files")?,
            ))
        }
        "hf_add" => ok(core.hf_add(arg(a, "args")?).map_err(err)?),
        "item_details" => ok(core.item_details(&arg::<String>(a, "id")?)),
        // "Extract" in the Download Complete window and the list's menu: a finished archive goes
        // into a new folder beside it. The answer has that folder, or the reason there is none
        // ("needsPassword", "missingParts", ...), for the app to ask or explain.
        "extract_item" => ok(app
            .rt
            .block_on(core.extract_item(
                &arg::<String>(a, "id")?,
                arg(a, "password")?,
                arg::<Option<bool>>(a, "remember")?.unwrap_or(false),
            ))
            .map_err(err)?),
        "update_item" => ok(core
            .update_item(&arg::<String>(a, "id")?, arg(a, "patch")?)
            .map_err(err)?),
        "start_items" => ok(core.start_items(&arg::<Vec<String>>(a, "ids")?)),
        "pause_items" => ok(core.pause_items(&arg::<Vec<String>>(a, "ids")?)),
        "pause_all" => ok(core.pause_all()),
        "resume_all" => ok(core.resume_all()),
        "delete_items" => ok(app
            .rt
            .block_on(core.delete_items(
                &arg::<Vec<String>>(a, "ids")?,
                arg(a, "deleteFiles")?,
                arg(a, "permanent")?,
            ))
            .map_err(err)?),
        "restore_items" => ok(core.restore_items(&arg::<Vec<String>>(a, "ids")?)),
        // "Remove finished downloads as soon as they finish": the app asks every few seconds,
        // and names the downloads its windows still show.
        "remove_just_finished" => {
            let shown: Vec<String> = arg(a, "shown")?;
            ok(app
                .rt
                .block_on(core.remove_just_finished(|id| shown.iter().any(|s| s == id))))
        }
        "empty_trash" => ok(app.rt.block_on(core.empty_trash()).map_err(err)?),
        "update_settings" => ok(core.update_settings(&a["patch"]).map_err(err)?),
        // yt-dlp's version and where it comes from, and the check for a newer one.
        "tool_status" => ok(app.rt.block_on(core.tool_status())),
        "update_ytdlp" => ok(app.rt.block_on(core.update_ytdlp()).map_err(err)?),
        "upsert_queue" => {
            let queues = core.upsert_queue(arg(a, "queue")?).map_err(err)?;
            core.arm_wake_timers();
            ok(queues)
        }
        "delete_queue" => ok(core.delete_queue(&arg::<String>(a, "id")?).map_err(err)?),
        "start_queue" => ok(core.start_queue(&arg::<String>(a, "id")?)),
        "stop_queue" => ok(core.stop_queue(&arg::<String>(a, "id")?)),
        "assign_to_queue" => {
            ok(core.assign_to_queue(&arg::<Vec<String>>(a, "ids")?, arg(a, "queueId")?))
        }
        "move_in_queue" => ok(core.move_in_queue(&arg::<Vec<String>>(a, "ids")?, arg(a, "delta")?)),
        "cancel_post_action" => ok(core.cancel_post_action()),
        // "When Downloads Finish": sleep, shut down or quit once, after what runs and waits now.
        "when_done" => ok(core.when_done()),
        "set_when_done" => ok(core.set_when_done(arg(a, "action")?)),
        // Points the browsers' native messaging at the host shipped next to the app binary.
        "register_integration" => {
            let host = std::env::current_exe()
                .map_err(|e| e.to_string())?
                .with_file_name(prism_native_host::HOST_BINARY_NAME);
            if !host.exists() {
                return Err(format!("Native host not found at {}", host.display()));
            }
            let options = prism_native_host::registration::RegisterOptions::new(&host);
            ok(prism_native_host::registration::register(&options).map_err(|e| e.to_string())?)
        }
        // Copied links with "Ask before adding copied links" off: into the list, to start later.
        "add_copied_links" => ok(core
            .add_copied_links(&arg::<Vec<String>>(a, "urls")?)
            .map_err(err)?),
        // The site grabber: a crawl tells of itself in `grabber` events, and is saved as a project.
        "grabber_projects" => ok(core.grabber_projects()),
        "start_grabber" => ok(core
            .start_grabber(arg(a, "projectId")?, arg(a, "name")?, arg(a, "config")?)
            .map_err(err)?),
        "stop_grabber" => ok(core.stop_grabber(&arg::<String>(a, "projectId")?)),
        "delete_grabber_project" => ok(core
            .delete_grabber_project(&arg::<String>(a, "projectId")?)
            .map_err(err)?),
        "download_grabbed" => ok(core
            .download_grabbed(
                &arg::<String>(a, "projectId")?,
                &arg::<Vec<String>>(a, "urls")?,
                arg(a, "saveDir")?,
                arg(a, "keepStructure")?,
                arg::<Option<_>>(a, "mode")?.unwrap_or_default(),
            )
            .map_err(err)?
            .len()),
        "remove_completed" => ok(app.rt.block_on(core.remove_completed()).map_err(err)?),
        "statistics" => ok(core.statistics().map_err(err)?),
        "clear_statistics" => ok(core.clear_statistics().map_err(err)?),
        // Tools: convert, make smaller, ZIP. ffmpeg is downloaded first if there is none
        // (`toolsProgress`); the jobs report as `mediaJob` events.
        "media_inspect" => ok(app.rt.block_on(core.media_inspect(arg(a, "paths")?))),
        "media_plan" => ok(core.media_plan(
            &arg::<Vec<prism_core::media::MediaInfo>>(a, "files")?,
            arg(a, "targetBytes")?,
        )),
        "media_start" => ok(core.media_start(arg(a, "request")?).map_err(err)?),
        "media_cancel" => ok(core.media_cancel(&arg::<String>(a, "id")?)),
        "media_clear" => ok(core.media_clear()),
        _ => Err(format!("unknown command: {cmd}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    extern "C" fn ignore(_: *const c_char) {}

    fn call(cmd: &str, args: Value) -> Value {
        let cmd = CString::new(cmd).unwrap();
        let args = CString::new(args.to_string()).unwrap();
        let raw = unsafe { prism_invoke(cmd.as_ptr(), args.as_ptr()) };
        let reply = serde_json::from_str(unsafe { CStr::from_ptr(raw) }.to_str().unwrap()).unwrap();
        unsafe { prism_free(raw) };
        reply
    }

    /// The arguments as the Mac app sends them.
    #[test]
    fn commands() {
        let dir = tempfile::tempdir().unwrap();
        unsafe { std::env::set_var(prism_core::paths::DATA_DIR_ENV, dir.path()) };
        // `tool_status` asks each tool for its version: none of this machine's are found.
        unsafe { std::env::set_var("PATH", dir.path()) };
        assert!(prism_start(ignore).is_null());

        let queues = call(
            "upsert_queue",
            json!({"queue": {
                "id": "", "name": "Night", "maxConcurrent": 2, "speedLimit": 0, "position": 0,
                "builtin": false, "running": false,
                "schedule": {"enabled": true, "startTime": "22:00", "days": [1, 2],
                    "retryFailed": false, "onComplete": {"type": "sleep"}, "wake": false},
            }}),
        );
        let night = queues["ok"]
            .as_array()
            .and_then(|q| q.iter().find(|q| q["name"] == "Night"))
            .unwrap_or_else(|| panic!("{queues}"))
            .clone();
        assert_eq!(night["schedule"]["onComplete"]["type"], "sleep");
        let id = night["id"].as_str().unwrap();

        for (cmd, args) in [
            ("assign_to_queue", json!({"ids": ["none"], "queueId": id})),
            ("assign_to_queue", json!({"ids": ["none"], "queueId": null})),
            ("move_in_queue", json!({"ids": ["none"], "delta": -1})),
            ("start_queue", json!({"id": id})),
            ("stop_queue", json!({"id": id})),
            ("cancel_post_action", json!({})),
            ("stop_grabber", json!({"projectId": "none"})),
            ("delete_grabber_project", json!({"projectId": "none"})),
        ] {
            assert_eq!(call(cmd, args.clone()), json!({"ok": null}), "{cmd} {args}");
        }
        assert_eq!(call("add_copied_links", json!({"urls": []})), json!({"ok": []}));

        // "When Downloads Finish": the app sends the action as the core's events name it.
        assert_eq!(call("when_done", json!({})), json!({"ok": {"type": "none"}}));
        assert_eq!(call("set_when_done", json!({"action": {"type": "sleep"}})), json!({"ok": null}));
        assert_eq!(call("when_done", json!({})), json!({"ok": {"type": "sleep"}}));
        assert_eq!(call("set_when_done", json!({"action": {"type": "none"}})), json!({"ok": null}));
        assert_eq!(call("remove_just_finished", json!({"shown": ["none"]})), json!({"ok": 0}));
        // No such download: an error, not a panic, with and without a password.
        for args in [json!({"id": "none"}), json!({"id": "none", "password": "x", "remember": true})] {
            assert!(call("extract_item", args.clone())["err"].is_string(), "{args}");
        }
        assert!(call("torrent_files", json!({"id": "none"}))["err"].is_string());
        assert!(call("set_torrent_files", json!({"id": "none", "files": [0]}))["err"].is_string());
        // The settings the app's new switches write.
        let patch = json!({
            "general": {"completionWindowInBackgroundOnly": true, "noCompletionWindowForQueues": true, "removeFinishedAtOnce": true},
            "downloads": {"limiterOffOnStart": true, "openWhenFinished": true, "openTypes": ["pdf", "epub"]},
            "archives": {"autoExtract": true, "deleteAfter": true},
            "proxy": {"onlyListed": true, "onlyFor": ["example.com"], "torrents": true},
            "connection": {"torrentFolder": "/tmp/t", "torrentNoFolder": true, "torrentWatch": "/tmp/w", "torrentPort": 4240},
            "capture": {"holdToCapture": true, "browserSession": "sites", "sessionSites": ["example.com"]},
            "video": {"audioFormat": "flac", "remuxToMp4": true, "removeAfterRemux": true, "playlistFolder": true},
            "sounds": {"onAdded": true},
        });
        let saved = call("update_settings", json!({"patch": patch}));
        for (section, keys) in patch.as_object().unwrap() {
            for (key, value) in keys.as_object().unwrap() {
                assert_eq!(&saved["ok"][section][key], value, "{section}.{key}: {saved}");
            }
        }

        let settings = call("update_settings", json!({"patch": {"downloads": {"maxSimultaneous": 2}}}));
        assert_eq!(settings["ok"]["downloads"]["maxSimultaneous"], 2);
        assert_eq!(settings["ok"]["downloads"]["defaultConnections"], 8);
        // What the app reads before its first window shows, and before it updates yt-dlp.
        assert_eq!(call("settings", json!({}))["ok"]["general"]["startMinimized"], false);
        assert!(call("tool_status", json!({}))["ok"]["ytDlp"]["source"].is_string());

        // A video page typed in opens the video window instead of the file dialog.
        let page = "https://www.youtube.com/watch?v=aqz-KE-bpKQ";
        let video = call("add_url", json!({"url": page}));
        assert_eq!(video["ok"]["kind"], "video", "{video}");
        let exists = call("video_file_exists", json!({"saveDir": dir.path(), "fileName": "a.mp4", "audio": false}));
        assert_eq!(exists, json!({"ok": false}));
        let added = call(
            "confirm_video",
            json!({"decision": {
                "captureId": video["ok"]["id"], "pageUrl": page, "title": "Bunny",
                "choice": {"id": "v720", "kind": "video", "label": "720p", "subLabel": "", "hdr": false,
                    "container": "mp4", "accelerable": false, "height": 720},
                "options": {"container": "mp4", "audioFormat": "mp3", "embedSubtitles": false,
                    "subLangs": ["en.*"], "sponsorblock": {"mode": "off", "categories": []}},
                "saveDir": dir.path(), "entries": [], "oneAtATime": false,
                "section": {"start": 5, "end": 20}, "fileName": "Bunny part",
                "mode": {"type": "later"},
            }}),
        );
        assert_eq!(added, json!({"ok": 1}));
        assert_eq!(call("cancel_video", json!({"id": "none"})), json!({"ok": null}));
        assert_eq!(
            call("reprobe_capture", json!({"id": "none", "username": "u", "password": "p"})),
            json!({"ok": null})
        );

        // Several links: a range makes a list, and the chosen ones are added for later.
        let batch = call("batch_from_pattern", json!({"pattern": "https://example.invalid/f[1-3].zip"}));
        assert_eq!(batch["ok"]["entries"][2]["fileName"], "f3.zip", "{batch}");
        let added = call(
            "confirm_batch",
            json!({"decision": {"id": batch["ok"]["id"], "mode": {"type": "later"},
                "urls": ["https://example.invalid/f1.zip", "https://example.invalid/f3.zip"]}}),
        );
        assert_eq!(added, json!({"ok": 2}));
        let range = call("expand_pattern", json!({"pattern": "https://example.invalid/f[08-10].zip"}));
        assert_eq!(
            range,
            json!({"ok": {"count": 3, "first": "https://example.invalid/f08.zip",
                "last": "https://example.invalid/f10.zip"}})
        );
        assert_eq!(call("zip_contents", json!({"id": "none"}))["err"], "zip:cancelled");
        assert_eq!(call("cancel_zip_file", json!({"id": "none", "index": 0})), json!({"ok": null}));
        let text = call("batch_from_text", json!({"text": "see https://example.invalid/a.pdf and b"}));
        assert_eq!(text["ok"]["entries"].as_array().map(Vec::len), Some(1), "{text}");
        assert_eq!(call("cancel_batch", json!({"id": text["ok"]["id"]})), json!({"ok": null}));

        // The details window: what it polls, and its speed limit.
        let item = call("bootstrap", json!({}))["ok"]["items"][0]["id"].clone();
        let details = call("item_details", json!({"id": item}));
        assert!(details["ok"]["segments"].is_array(), "{details}");
        assert!(details["ok"]["speedHistory"].is_array());
        let limited = call("update_item", json!({"id": item, "patch": {"speedLimit": 2048}}));
        assert_eq!(limited["ok"]["speedLimit"], 2048, "{limited}");

        // A magnet link typed in opens "Add torrent"; added for later, nothing connects.
        let magnet = "magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10";
        assert_eq!(call("add_url", json!({"url": magnet}))["ok"]["kind"], "torrent");
        let torrent = call(
            "add_torrent",
            json!({"source": {"type": "url", "value": magnet}, "name": "Sintel", "size": 5,
                "onlyFiles": [0, 2], "saveDir": dir.path(), "category": "video",
                "mode": {"type": "later"}}),
        );
        assert_eq!(torrent["ok"]["kind"], "torrent", "{torrent}");
        assert_eq!(torrent["ok"]["category"], "video");
        let file = call(
            "add_torrent",
            json!({"source": {"type": "file", "value": "ZDFlZQ=="}, "name": "File", "size": null,
                "onlyFiles": null, "saveDir": null, "category": null, "mode": {"type": "later"}}),
        );
        assert_eq!(file["ok"]["category"], "other", "{file}");

        assert_eq!(call("clear_statistics", json!({})), json!({"ok": null}));
        assert_eq!(call("statistics", json!({}))["ok"]["total"]["files"], 0);
        // A Hugging Face model: its page typed in opens the model sheet, not the file dialog;
        // the chosen files are added for later, and are then known to be in the list.
        let page = call("add_url", json!({"url": "https://huggingface.co/Qwen/Qwen3-8B"}));
        assert_eq!(page["ok"]["fileName"], "", "{page}");
        assert!(call("hf_context", json!({}))["ok"]["folder"].is_string());
        let model = json!({"kind": "model", "id": "Qwen/Qwen3-8B", "sha": "c0ffee",
            "folder": dir.path(), "files": [{"path": "config.json", "size": 5, "sha256": null}]});
        let mut later = model.clone();
        later["mode"] = json!({"type": "later"});
        assert_eq!(call("hf_add", json!({"args": later})), json!({"ok": 1}));
        let present = call("hf_present", json!({"args": model}));
        assert_eq!(present["ok"]["listed"], json!(["config.json"]), "{present}");
        // Tools: a file that is no picture, music or video needs no ffmpeg, and can't shrink.
        let read = call("media_inspect", json!({"paths": [dir.path().join("notes.txt")]}));
        assert_eq!(read["ok"][0]["kind"], "other", "{read}");
        let plan = call("media_plan", json!({"files": read["ok"], "targetBytes": 20_000_000}));
        assert!(plan["ok"][0]["verdict"].is_string(), "{plan}");
        assert_eq!(call("media_cancel", json!({"id": "none"})), json!({"ok": null}));
        assert_eq!(call("media_clear", json!({})), json!({"ok": []}));
        assert_eq!(call("grabber_projects", json!({})), json!({"ok": []}));
        let grabbed = call(
            "download_grabbed",
            json!({"projectId": "none", "urls": [], "saveDir": null, "keepStructure": false}),
        );
        assert!(grabbed["err"].is_string(), "{grabbed}");

        let left = call("delete_queue", json!({"id": id}));
        assert!(left["ok"].as_array().unwrap().iter().all(|q| q["name"] != "Night"), "{left}");
        assert!(call("nonsense", json!({}))["err"].is_string());
    }
}
