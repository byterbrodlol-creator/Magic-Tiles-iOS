//! Isolated, single-track feasibility probe. No client impersonation,
//! download, credential caching, DRM changes or automatic fallback.
use librespot_core::{authentication::Credentials, config::SessionConfig, session::Session, SpotifyUri};
use librespot_playback::{audio_backend, config::{AudioFormat, PlayerConfig}, mixer::NoOpVolume, player::{Player, PlayerEvent}};
use std::{ffi::{c_char, CStr}, sync::{Arc, atomic::{AtomicU64, Ordering}}, time::Duration};
use tokio::sync::mpsc;

const CONNECTING: u32 = 1;
const LOADING: u32 = 2;
const PLAYING: u32 = 3;
const PAUSED: u32 = 4;
const ENDED: u32 = 5;
const FAILED: u32 = 6;
const STOPPED: u32 = 7;

#[derive(Debug)]
enum Command { Pause, Resume, Seek(u32), Close }

pub struct Probe {
    commands: mpsc::Sender<Command>,
    snapshot: Arc<AtomicU64>,
}
fn report(snapshot: &AtomicU64, state: u32, position_ms: u32) {
    snapshot.store((u64::from(state) << 32) | u64::from(position_ms), Ordering::Release);
}
fn position(snapshot: &AtomicU64) -> u32 { snapshot.load(Ordering::Acquire) as u32 }

fn track_uri(value: &str) -> Option<SpotifyUri> {
    let id = value.strip_prefix("spotify:track:")?;
    if id.len() != 22 || !id.bytes().all(|c| c.is_ascii_alphanumeric()) { return None; }
    SpotifyUri::from_uri(value).ok()
}

async fn run(client_id: String, token: String, uri: SpotifyUri,
             mut commands: mpsc::Receiver<Command>, snapshot: Arc<AtomicU64>) {
    // Use only the caller's registered, authorized client ID. Never retry
    // with an upstream/default official-client identity.
    let mut config = SessionConfig::default();
    config.client_id = client_id;
    let session = Session::new(config, None);
    let credentials = Credentials::with_access_token(token);
    let connected = tokio::select! {
        result = tokio::time::timeout(Duration::from_secs(20), session.connect(credentials, false)) => matches!(result, Ok(Ok(()))),
        _ = commands.recv() => { session.shutdown(); return; }
    };
    if !connected { report(&snapshot, FAILED, 0); session.shutdown(); return; }
    let Some(backend) = audio_backend::find(Some("rodio".to_owned())) else {
        report(&snapshot, FAILED, 0); session.shutdown(); return;
    };
    let mut player_config = PlayerConfig::default();
    player_config.position_update_interval = Some(Duration::from_millis(250));
    let player = Player::new(player_config, session.clone(), Box::new(NoOpVolume),
                             move || backend(None, AudioFormat::F32));
    let mut events = player.get_player_event_channel();
    report(&snapshot, LOADING, 0);
    player.load(uri, true, 0);
    loop {
        tokio::select! {
            command = commands.recv() => match command {
                Some(Command::Pause) => player.pause(),
                Some(Command::Resume) => player.play(),
                Some(Command::Seek(ms)) => player.seek(ms),
                Some(Command::Close) | None => break,
            },
            event = events.recv() => match event {
                Some(PlayerEvent::Playing { position_ms, .. }) => report(&snapshot, PLAYING, position_ms),
                Some(PlayerEvent::Paused { position_ms, .. }) => report(&snapshot, PAUSED, position_ms),
                Some(PlayerEvent::Loading { position_ms, .. }) => report(&snapshot, LOADING, position_ms),
                Some(PlayerEvent::PositionChanged { position_ms, .. } | PlayerEvent::Seeked { position_ms, .. } | PlayerEvent::PositionCorrection { position_ms, .. }) => {
                    let state = (snapshot.load(Ordering::Acquire) >> 32) as u32;
                    report(&snapshot, state, position_ms);
                },
                Some(PlayerEvent::EndOfTrack { .. }) => { report(&snapshot, ENDED, position(&snapshot)); break; },
                Some(PlayerEvent::Stopped { .. }) => { report(&snapshot, STOPPED, position(&snapshot)); break; },
                Some(PlayerEvent::Unavailable { .. } | PlayerEvent::SessionDisconnected { .. }) | None => {
                    report(&snapshot, FAILED, position(&snapshot)); break;
                },
                _ => {},
            }
        }
    }
    player.stop();
    session.shutdown();
}

// C ABI safety: non-null pointers must reference valid NUL-terminated
// strings for the duration of the call. Handle ownership is exclusive to
// the caller; destroy must not race with any other handle call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn spectrum_probe_start(client_id: *const c_char, token: *const c_char,
                                               uri: *const c_char) -> *mut Probe {
    let create = || -> Option<Box<Probe>> {
        if client_id.is_null() || token.is_null() || uri.is_null() { return None; }
        let client_id = unsafe { CStr::from_ptr(client_id) }.to_str().ok()?.to_owned();
        let token = unsafe { CStr::from_ptr(token) }.to_str().ok()?.to_owned();
        let uri = track_uri(unsafe { CStr::from_ptr(uri) }.to_str().ok()?)?;
        if client_id.trim().is_empty() || token.trim().is_empty() { return None; }
        let (commands, rx) = mpsc::channel(16);
        let snapshot = Arc::new(AtomicU64::new(u64::from(CONNECTING) << 32));
        let status = snapshot.clone();
        std::thread::Builder::new().name("spectrum-native-probe".into()).spawn(move || {
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                match tokio::runtime::Builder::new_multi_thread().enable_all().worker_threads(2).build() {
                    Ok(runtime) => runtime.block_on(run(client_id, token, uri, rx, status.clone())),
                    Err(_) => report(&status, FAILED, 0),
                }
            }));
            if result.is_err() { report(&status, FAILED, 0); }
        }).ok()?;
        Some(Box::new(Probe { commands, snapshot }))
    };
    std::panic::catch_unwind(create).ok().flatten().map_or(std::ptr::null_mut(), Box::into_raw)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn spectrum_probe_snapshot(handle: *const Probe) -> u64 {
    unsafe { handle.as_ref() }.map_or(0, |p| p.snapshot.load(Ordering::Acquire))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn spectrum_probe_command(handle: *const Probe, action: u32, value: u32) -> bool {
    let Some(p) = (unsafe { handle.as_ref() }) else { return false; };
    let cmd = match action { 1 => Command::Pause, 2 => Command::Resume, 3 => Command::Seek(value), _ => return false };
    p.commands.try_send(cmd).is_ok()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn spectrum_probe_destroy(handle: *mut Probe) {
    if !handle.is_null() {
        let p = unsafe { Box::from_raw(handle) };
        let _ = p.commands.try_send(Command::Close);
        // Dropping the sender also closes the receiver if the queue is full.
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn rejects_non_track_inputs() {
        assert!(track_uri("").is_none());
        assert!(track_uri("spotify:playlist:0000000000000000000000").is_none());
        assert!(track_uri("spotify:track:invalid").is_none());
        assert!(track_uri("spotify:track:0000000000000000000000").is_some());
    }
    #[test] fn coherent_snapshot() {
        let state = AtomicU64::new(0);
        report(&state, PLAYING, 1234);
        assert_eq!(state.load(Ordering::Acquire) >> 32, u64::from(PLAYING));
        assert_eq!(position(&state), 1234);
    }
}
