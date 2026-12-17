use crate::{wasapi_probe::ComApartment, Result};
use std::sync::{mpsc, Arc, RwLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};
use wasapi::{DeviceEnumerator, DeviceEventCallbacks, Direction, Role};
use windows::core::PWSTR;
use windows::Win32::Devices::FunctionDiscovery::{
    PKEY_DeviceInterface_FriendlyName, PKEY_Device_DeviceDesc, PKEY_Device_FriendlyName,
};
use windows::Win32::Media::Audio::*;
use windows::Win32::System::Com::StructuredStorage::{
    PropVariantClear, PropVariantToStringAlloc, PropVariantToUInt32,
};
use windows::Win32::System::Com::{CoCreateInstance, CoTaskMemFree, CLSCTX_ALL, STGM_READ};

pub struct WinWatchableEndpoint {
    pub device_id: String,
    pub name: String,
    pub state: String,
    pub is_default: bool,
    pub is_headphone_hint: bool,
}

#[derive(Clone)]
pub struct WinActiveRenderEndpoint {
    pub device_id: String,
    pub name: String,
    pub is_default: bool,
}

pub fn current_active_render_endpoints() -> Result<Vec<WinActiveRenderEndpoint>> {
    let _com = ComApartment::enter()?;
    let enumerator = DeviceEnumerator::new()?;
    read_active_endpoints(&enumerator)
}

fn read_active_endpoints(enumerator: &DeviceEnumerator) -> Result<Vec<WinActiveRenderEndpoint>> {
    let default = match enumerator.get_default_device(Direction::Render) {
        Ok(device) => Some(device.get_id()?),
        Err(wasapi::WasapiError::Windows(err))
            if err.code() == windows::Win32::Foundation::ERROR_NOT_FOUND.to_hresult() =>
        {
            None
        }
        Err(error) => return Err(error.into()),
    };
    let devices = enumerator.get_device_collection(Direction::Render)?;
    let mut endpoints = Vec::new();
    for i in 0..devices.get_nbr_devices()? {
        let device = devices.get_device_at_index(i)?;
        let device_id = device.get_id()?;
        endpoints.push(WinActiveRenderEndpoint {
            is_default: default.as_ref() == Some(&device_id),
            name: device.get_friendlyname().unwrap_or_default(),
            device_id,
        });
    }
    Ok(endpoints)
}

pub struct WinAudioDeviceEvent {
    pub device_id: String,
    pub device_name: String,
    pub became_default: bool,
    pub became_active: bool,
}

// GetId and PropVariantToStringAlloc both transfer a COM task allocation.
unsafe fn take_string(value: PWSTR) -> Option<String> {
    unsafe {
        let text = value.to_string().ok();
        CoTaskMemFree(Some(value.0.cast()));
        text
    }
}

fn properties(device: &IMMDevice) -> (Option<String>, bool) {
    unsafe {
        let Ok(store) = device.OpenPropertyStore(STGM_READ) else {
            return (None, false);
        };
        let name = [
            PKEY_Device_FriendlyName,
            PKEY_DeviceInterface_FriendlyName,
            PKEY_Device_DeviceDesc,
        ]
        .iter()
        .find_map(|key| {
            let mut value = store.GetValue(key).ok()?;
            let text = PropVariantToStringAlloc(&value)
                .ok()
                .and_then(|s| take_string(s));
            let _ = PropVariantClear(&mut value);
            text.filter(|s| !s.trim().is_empty())
        });
        let hint = store
            .GetValue(&PKEY_AudioEndpoint_FormFactor)
            .is_ok_and(|mut value| {
                let form = PropVariantToUInt32(&value);
                let _ = PropVariantClear(&mut value);
                matches!(form, Ok(3 | 5))
            });
        (name, hint)
    }
}

pub fn enumerate_watchable_render_endpoints() -> Result<Vec<WinWatchableEndpoint>> {
    let _com = ComApartment::enter()?;
    let mut endpoints = Vec::new();
    unsafe {
        let enumerator: IMMDeviceEnumerator =
            CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        let default = enumerator
            .GetDefaultAudioEndpoint(eRender, eConsole)
            .and_then(|d| d.GetId())
            .ok()
            .and_then(|id| take_string(id));
        let devices = enumerator.EnumAudioEndpoints(
            eRender,
            DEVICE_STATE(
                DEVICE_STATE_ACTIVE.0 | DEVICE_STATE_UNPLUGGED.0 | DEVICE_STATE_NOTPRESENT.0,
            ),
        )?;
        for index in 0..devices.GetCount()? {
            let device = devices.Item(index)?;
            let Some(device_id) = take_string(device.GetId()?) else {
                continue;
            };
            let state = match device.GetState()? {
                DEVICE_STATE_ACTIVE => "active",
                DEVICE_STATE_UNPLUGGED => "unplugged",
                DEVICE_STATE_NOTPRESENT => "not_present",
                _ => continue,
            };
            let (name, is_headphone_hint) = properties(&device);
            endpoints.push(WinWatchableEndpoint {
                is_default: default.as_ref() == Some(&device_id),
                name: name.unwrap_or_else(|| device_id.clone()),
                device_id,
                state: state.into(),
                is_headphone_hint,
            });
        }
    }
    let rank = |d: &WinWatchableEndpoint| {
        (
            !d.is_default,
            match d.state.as_str() {
                "active" if d.is_headphone_hint => 0,
                "active" => 1,
                "unplugged" => 2,
                _ => 3,
            },
        )
    };
    endpoints.sort_by(|a, b| {
        rank(a)
            .cmp(&rank(b))
            .then_with(|| a.name.cmp(&b.name))
            .then_with(|| a.device_id.cmp(&b.device_id))
    });
    Ok(endpoints)
}

#[derive(Default)]
struct RenderState {
    active: Vec<WinActiveRenderEndpoint>,
    error: Option<String>,
}

impl RenderState {
    fn read(enumerator: &DeviceEnumerator) -> Result<Vec<WinActiveRenderEndpoint>> {
        read_active_endpoints(enumerator).or_else(|_| {
            thread::sleep(Duration::from_millis(100));
            read_active_endpoints(enumerator)
        })
    }
}

enum Signal {
    // Keep raw callback payloads off the COM thread. Only the settled snapshot
    // determines transitions, since individual notifications may be stale.
    Changed {
        _id: Option<String>,
        _state: Option<wasapi::DeviceState>,
    },
    Stop,
}

pub struct WinAudioDeviceWatcher {
    state: Arc<RwLock<RenderState>>,
    tx: mpsc::Sender<Signal>,
    worker: Option<JoinHandle<()>>,
}

impl WinAudioDeviceWatcher {
    /// Last successful snapshot, including while a read is being retried.
    pub fn active_endpoints(&self) -> Vec<WinActiveRenderEndpoint> {
        self.state.read().unwrap().active.clone()
    }

    /// Admission must never rely on a stale snapshot after a failed read.
    pub fn try_active_endpoints(&self) -> Result<Vec<WinActiveRenderEndpoint>> {
        let state = self.state.read().unwrap();
        match &state.error {
            Some(error) => Err(error.clone().into()),
            None => Ok(state.active.clone()),
        }
    }

    pub fn start(on_event: impl Fn(WinAudioDeviceEvent) + Send + 'static) -> Result<Self> {
        let state = Arc::new(RwLock::new(RenderState::default()));
        let cache = Arc::clone(&state);
        let (tx, rx) = mpsc::channel();
        let (ready, started) = mpsc::channel();
        let notify = tx.clone();
        let worker = thread::Builder::new()
            .name("win-audio-device-watch".into())
            .spawn(move || {
                let run = || -> Result<()> {
                    let _com = ComApartment::enter()?;
                    let enumerator = DeviceEnumerator::new()?;
                    let mut callbacks = DeviceEventCallbacks::new();
                    let default = notify.clone();
                    callbacks.set_default_device_callback(move |direction, role, id| {
                        if direction == Direction::Render
                            && matches!(role, Role::Console | Role::Multimedia)
                        {
                            let _ = default.send(Signal::Changed {
                                _id: id,
                                _state: None,
                            });
                        }
                    });
                    let state = notify.clone();
                    callbacks.set_device_state_callback(move |id, new_state| {
                        let _ = state.send(Signal::Changed {
                            _id: Some(id),
                            _state: Some(new_state),
                        });
                    });
                    let added = notify.clone();
                    callbacks.set_device_added_callback(move |id| {
                        let _ = added.send(Signal::Changed {
                            _id: Some(id),
                            _state: None,
                        });
                    });
                    callbacks.set_device_removed_callback(move |id| {
                        let _ = notify.send(Signal::Changed {
                            _id: Some(id),
                            _state: None,
                        });
                    });
                    let _registration = enumerator.register_notification_callback(callbacks)?;
                    cache.write().unwrap().active = RenderState::read(&enumerator)?;
                    ready.send(Ok(()))?;
                    while let Ok(Signal::Changed { .. }) = rx.recv() {
                        let burst_started = Instant::now();
                        loop {
                            let remaining =
                                Duration::from_millis(750).saturating_sub(burst_started.elapsed());
                            if remaining.is_zero() {
                                break;
                            }
                            match rx.recv_timeout(remaining.min(Duration::from_millis(250))) {
                                Ok(Signal::Changed { .. }) => continue,
                                Ok(Signal::Stop) | Err(mpsc::RecvTimeoutError::Disconnected) => {
                                    return Ok(())
                                }
                                Err(mpsc::RecvTimeoutError::Timeout) => break,
                            }
                        }
                        let current = match RenderState::read(&enumerator) {
                            Ok(active) => active,
                            Err(error) => {
                                cache.write().unwrap().error = Some(error.to_string());
                                continue;
                            }
                        };
                        let previous = {
                            let mut state = cache.write().unwrap();
                            state.error = None;
                            std::mem::replace(&mut state.active, current.clone())
                        };
                        for device in current {
                            let old = previous.iter().find(|d| d.device_id == device.device_id);
                            let became_default =
                                device.is_default && !old.is_some_and(|d| d.is_default);
                            let became_active = old.is_none();
                            if became_default || became_active {
                                on_event(WinAudioDeviceEvent {
                                    device_id: device.device_id,
                                    device_name: device.name,
                                    became_default,
                                    became_active,
                                });
                            }
                        }
                    }
                    Ok(())
                };
                if let Err(error) = run() {
                    let _ = ready.send(Err(error));
                }
            })?;
        let watcher = Self {
            state,
            tx,
            worker: Some(worker),
        };
        started.recv()??;
        Ok(watcher)
    }
}

impl Drop for WinAudioDeviceWatcher {
    fn drop(&mut self) {
        let _ = self.tx.send(Signal::Stop);
        if let Some(worker) = self.worker.take() {
            if worker.thread().id() != thread::current().id() {
                let _ = worker.join();
            }
        }
    }
}
