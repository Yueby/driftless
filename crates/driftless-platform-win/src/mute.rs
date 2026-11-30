use std::ptr;
use windows::Win32::Foundation::RPC_E_CHANGED_MODE;
use windows::Win32::Media::Audio::{
    eConsole, eRender, Endpoints::IAudioEndpointVolume, IMMDeviceEnumerator, MMDeviceEnumerator,
};
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_ALL, COINIT_MULTITHREADED,
};

use crate::Result;

struct ComApartment(bool);

impl ComApartment {
    fn enter() -> Result<Self> {
        let result = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
        if result == RPC_E_CHANGED_MODE {
            return Ok(Self(false));
        }
        result.ok()?;
        Ok(Self(true))
    }
}

impl Drop for ComApartment {
    fn drop(&mut self) {
        if self.0 {
            unsafe { CoUninitialize() };
        }
    }
}

pub struct LocalSpeakerMuteGuard {
    endpoint: IAudioEndpointVolume,
    restore_unmute: bool,
    _apartment: ComApartment,
}

impl LocalSpeakerMuteGuard {
    pub fn mute_default() -> Result<Self> {
        let apartment = ComApartment::enter()?;
        let endpoint: IAudioEndpointVolume = unsafe {
            let enumerator: IMMDeviceEnumerator =
                CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
            enumerator
                .GetDefaultAudioEndpoint(eRender, eConsole)?
                .Activate(CLSCTX_ALL, None)?
        };
        let restore_unmute = unsafe { !endpoint.GetMute()?.as_bool() };
        if restore_unmute {
            unsafe { endpoint.SetMute(true, ptr::null())? };
        }
        Ok(Self {
            endpoint,
            restore_unmute,
            _apartment: apartment,
        })
    }
}

impl Drop for LocalSpeakerMuteGuard {
    fn drop(&mut self) {
        if self.restore_unmute {
            let _ = unsafe { self.endpoint.SetMute(false, ptr::null()) };
        }
    }
}
