use crate::{wasapi_probe::ComApartment, Result};
use base64::{engine::general_purpose::STANDARD, Engine as _};
use std::{os::windows::ffi::OsStrExt, path::Path, sync::Mutex};
use windows::core::{w, Interface, Owned, HRESULT, PCWSTR};
use windows::Win32::{
    Foundation::{ERROR_CANCELLED, WAIT_OBJECT_0},
    Globalization::{CompareStringOrdinal, CSTR_EQUAL},
    NetworkManagement::WindowsFirewall::{
        INetFwPolicy2, INetFwRule, NetFwPolicy2, NET_FW_ACTION_ALLOW, NET_FW_ACTION_BLOCK,
        NET_FW_MODIFY_STATE_GP_OVERRIDE, NET_FW_MODIFY_STATE_INBOUND_BLOCKED,
        NET_FW_MODIFY_STATE_OK, NET_FW_PROFILE2_DOMAIN, NET_FW_PROFILE2_PRIVATE,
        NET_FW_PROFILE2_PUBLIC, NET_FW_PROFILE_TYPE2, NET_FW_RULE_DIR_IN,
    },
    System::{
        Com::{CoCreateInstance, CLSCTX_INPROC_SERVER},
        Environment::ExpandEnvironmentStringsW,
        Ole::IEnumVARIANT,
        SecurityCenter::{
            WscGetSecurityProviderHealth, WSC_SECURITY_PROVIDER_FIREWALL,
            WSC_SECURITY_PROVIDER_HEALTH_GOOD, WSC_SECURITY_PROVIDER_HEALTH_POOR,
        },
        SystemInformation::GetSystemDirectoryW,
        Threading::{GetExitCodeProcess, WaitForSingleObject, INFINITE},
        Variant::{VariantClear, VARIANT, VT_DISPATCH, VT_UNKNOWN},
    },
    UI::{
        Shell::{
            ShellExecuteExW, SEE_MASK_FLAG_NO_UI, SEE_MASK_NOASYNC, SEE_MASK_NOCLOSEPROCESS,
            SHELLEXECUTEINFOW,
        },
        WindowsAndMessaging::SW_HIDE,
    },
};

const PROFILES: [(NET_FW_PROFILE_TYPE2, &str); 3] = [
    (NET_FW_PROFILE2_DOMAIN, "Domain"),
    (NET_FW_PROFILE2_PRIVATE, "Private"),
    (NET_FW_PROFILE2_PUBLIC, "Public"),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FirewallVerdict {
    Ok,
    Blocked,
    NoAllowForProfile,
    PolicyManaged,
    Off,
    Unknown,
}

impl FirewallVerdict {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Blocked => "blocked",
            Self::NoAllowForProfile => "no_allow_for_profile",
            Self::PolicyManaged => "policy_managed",
            Self::Off => "off",
            Self::Unknown => "unknown",
        }
    }
}

#[derive(Debug)]
pub struct FirewallStatus {
    pub verdict: FirewallVerdict,
    pub exe_path: String,
    pub profiles: Vec<String>,
}

#[derive(Debug)]
pub enum FixOutcome {
    Applied(FirewallStatus),
    Removed(FirewallStatus),
    Cancelled,
    Failed(String),
}

#[derive(Default)]
struct FirewallInput {
    active_profiles: i32,
    enabled_profiles: i32,
    default_block_profiles: i32,
    block_all_inbound: bool,
    policy_managed: bool,
    other_firewall_active: bool,
    allow_rule_profiles: i32,
    block_rule_profiles: i32,
}

fn assess(input: &FirewallInput) -> FirewallVerdict {
    let enabled = input.active_profiles & input.enabled_profiles;
    if input.active_profiles == 0 || input.other_firewall_active {
        FirewallVerdict::Unknown
    } else if enabled == 0 {
        FirewallVerdict::Off
    } else if input.policy_managed {
        FirewallVerdict::PolicyManaged
    } else if input.block_all_inbound || input.block_rule_profiles & enabled != 0 {
        FirewallVerdict::Blocked
    } else if input.default_block_profiles & enabled & !input.allow_rule_profiles != 0 {
        FirewallVerdict::NoAllowForProfile
    } else {
        FirewallVerdict::Ok
    }
}

pub fn check() -> FirewallStatus {
    let exe = std::env::current_exe();
    let mut status = FirewallStatus {
        verdict: FirewallVerdict::Unknown,
        exe_path: exe
            .as_ref()
            .map(|path| path.to_string_lossy().into_owned())
            .unwrap_or_default(),
        profiles: Vec::new(),
    };
    if let Ok(path) = exe {
        if let Ok(input) = read_policy(&path, &mut status.profiles) {
            status.verdict = assess(&input);
        }
    }
    status
}

fn read_policy(exe: &Path, profile_names: &mut Vec<String>) -> Result<FirewallInput> {
    let _com = ComApartment::enter()?;
    // The COM interfaces and all rules are released before the apartment exits.
    unsafe {
        let policy: INetFwPolicy2 = CoCreateInstance(&NetFwPolicy2, None, CLSCTX_INPROC_SERVER)?;
        let active_profiles = policy.CurrentProfileTypes()?;
        let mut input = FirewallInput::default();
        for (profile, name) in PROFILES {
            if active_profiles & profile.0 != 0 {
                profile_names.push(name.into());
                input.active_profiles |= profile.0;
            }
        }
        for (profile, _) in PROFILES {
            if input.active_profiles & profile.0 == 0
                || !policy.get_FirewallEnabled(profile)?.as_bool()
            {
                continue;
            }
            input.enabled_profiles |= profile.0;
            input.block_all_inbound |= policy.get_BlockAllInboundTraffic(profile)?.as_bool();
            match policy.get_DefaultInboundAction(profile)? {
                NET_FW_ACTION_BLOCK => input.default_block_profiles |= profile.0,
                NET_FW_ACTION_ALLOW => {}
                _ => return Err("Unrecognized default firewall action".into()),
            }
        }
        if input.active_profiles == 0 {
            return Ok(input);
        }
        if input.enabled_profiles == 0 {
            // A healthy firewall reported by Security Center while Defender's
            // active profiles are off indicates another firewall may be running.
            let mut health = WSC_SECURITY_PROVIDER_HEALTH_POOR;
            WscGetSecurityProviderHealth(WSC_SECURITY_PROVIDER_FIREWALL.0 as u32, &mut health)?;
            input.other_firewall_active = health == WSC_SECURITY_PROVIDER_HEALTH_GOOD;
            return Ok(input);
        }
        match policy.LocalPolicyModifyState()? {
            NET_FW_MODIFY_STATE_GP_OVERRIDE => input.policy_managed = true,
            NET_FW_MODIFY_STATE_INBOUND_BLOCKED => input.block_all_inbound = true,
            NET_FW_MODIFY_STATE_OK => {}
            _ => return Err("Unrecognized firewall policy modify state".into()),
        }
        if !input.policy_managed && !input.block_all_inbound {
            read_rules(&policy, exe, &mut input)?;
        }
        Ok(input)
    }
}

#[derive(Default)]
struct RuleVariant(VARIANT);

impl RuleVariant {
    fn rule(&self) -> Result<INetFwRule> {
        // Inspect the VARIANT type before accessing its corresponding union member.
        unsafe {
            let value = &*self.0.Anonymous.Anonymous;
            match value.vt {
                VT_DISPATCH => value.Anonymous.pdispVal.as_ref().map(Interface::cast),
                VT_UNKNOWN => value.Anonymous.punkVal.as_ref().map(Interface::cast),
                _ => None,
            }
            .ok_or("Expected a firewall rule from the COM enumerator")?
            .map_err(Into::into)
        }
    }
}

impl Drop for RuleVariant {
    fn drop(&mut self) {
        let _ = unsafe { VariantClear(&mut self.0) };
    }
}

fn read_rules(policy: &INetFwPolicy2, exe: &Path, input: &mut FirewallInput) -> Result<()> {
    let exe = normalize_path(exe.as_os_str().encode_wide());
    unsafe {
        let rules: IEnumVARIANT = policy.Rules()?._NewEnum()?.cast()?;
        loop {
            let mut item = RuleVariant::default();
            let mut fetched = 0;
            rules
                .Next(std::slice::from_mut(&mut item.0), &mut fetched)
                .ok()?;
            if fetched == 0 {
                break;
            }
            let rule = item.rule()?;
            if rule.Direction()? != NET_FW_RULE_DIR_IN || !rule.Enabled()?.as_bool() {
                continue;
            }
            let profiles = rule.Profiles()? & input.enabled_profiles;
            if profiles == 0 || !matches_program(&rule.ApplicationName()?, &exe)? {
                continue;
            }
            match rule.Action()? {
                NET_FW_ACTION_ALLOW => input.allow_rule_profiles |= profiles,
                NET_FW_ACTION_BLOCK => input.block_rule_profiles |= profiles,
                _ => return Err("Unrecognized inbound firewall rule action".into()),
            }
        }
    }
    Ok(())
}

fn normalize_path(units: impl IntoIterator<Item = u16>) -> Vec<u16> {
    let mut path: Vec<_> = units
        .into_iter()
        .map(|unit| {
            if unit == u16::from(b'/') {
                u16::from(b'\\')
            } else {
                unit
            }
        })
        .collect();
    let verbatim = w!(r"\\?\");
    let verbatim_unc = w!(r"\\?\UNC\");
    let verbatim = unsafe { verbatim.as_wide() };
    let verbatim_unc = unsafe { verbatim_unc.as_wide() };
    if path.starts_with(verbatim) {
        let is_unc = path.get(..verbatim_unc.len()).is_some_and(|prefix| {
            (unsafe { CompareStringOrdinal(prefix, verbatim_unc, true) }) == CSTR_EQUAL
        });
        if is_unc {
            path.drain(2..verbatim_unc.len());
        } else {
            path.drain(..verbatim.len());
        }
    }
    path
}

fn matches_program(program: &[u16], exe: &[u16]) -> Result<bool> {
    if program.is_empty() {
        return Ok(false);
    }
    let original = normalize_path(program.iter().copied());
    if unsafe { CompareStringOrdinal(&original, exe, true) } == CSTR_EQUAL {
        return Ok(true);
    }
    if !program.contains(&u16::from(b'%')) {
        return Ok(false);
    }
    let mut terminated = program.to_vec();
    terminated.push(0);
    let source = PCWSTR(terminated.as_ptr());
    let size = unsafe { ExpandEnvironmentStringsW(source, None) };
    let mut expanded = vec![0; size as usize];
    let written = unsafe { ExpandEnvironmentStringsW(source, Some(&mut expanded)) };
    if written == 0 || written > size {
        return Err("Could not expand the firewall rule's program path".into());
    }
    expanded.truncate(written as usize - 1);
    Ok(unsafe { CompareStringOrdinal(&normalize_path(expanded), exe, true) } == CSTR_EQUAL)
}

// Serialize local changes so concurrent apply/remove calls do not interleave.
static RULE_CHANGE: Mutex<()> = Mutex::new(());

pub fn apply_fix() -> FixOutcome {
    let Ok(exe) = std::env::current_exe() else {
        return FixOutcome::Failed("Could not determine the Driftless executable path".into());
    };
    let Ok(exe) = String::from_utf16(&normalize_path(exe.as_os_str().encode_wide())) else {
        return FixOutcome::Failed("The Driftless executable path is not valid UTF-16 text".into());
    };
    change_rules(&apply_script(&exe), FixOutcome::Applied)
}

pub fn remove_rule() -> FixOutcome {
    change_rules(&remove_script(), FixOutcome::Removed)
}

const SCRIPT_HEADER: &str = r#"$ErrorActionPreference = 'Stop'
Import-Module -Name "$PSHOME\Modules\NetSecurity\NetSecurity.psd1"
"#;

fn apply_script(exe: &str) -> String {
    // PowerShell treats smart single quotation marks as string delimiters too.
    let mut literal = String::from("'");
    for ch in exe.chars() {
        literal.push(ch);
        if matches!(ch, '\'' | '\u{2018}' | '\u{2019}' | '\u{201a}' | '\u{201b}') {
            literal.push(ch);
        }
    }
    literal.push('\'');

    // Enumerate filters so stored paths with variables or different separators are
    // matched as literals and an empty match is a successful first-time install.
    format!(
        r#"{SCRIPT_HEADER}$exe = {literal}
function Normalize-Program([string]$path) {{
    $path = $path.Replace('/', '\')
    if ($path.StartsWith('\\?\UNC\', [StringComparison]::OrdinalIgnoreCase)) {{
        return '\\' + $path.Substring(8)
    }}
    if ($path.StartsWith('\\?\', [StringComparison]::Ordinal)) {{
        return $path.Substring(4)
    }}
    return $path
}}
$filters = NetSecurity\Get-NetFirewallApplicationFilter -PolicyStore PersistentStore -All |
    Where-Object {{
        $program = [string]$_.Program
        [string]::Equals((Normalize-Program $program), $exe, [StringComparison]::OrdinalIgnoreCase) -or
        [string]::Equals((Normalize-Program ([Environment]::ExpandEnvironmentVariables($program))), $exe, [StringComparison]::OrdinalIgnoreCase)
    }}
foreach ($filter in $filters) {{
    foreach ($rule in ($filter | NetSecurity\Get-NetFirewallRule)) {{
        if ($rule.Direction -eq 'Inbound') {{
            NetSecurity\Remove-NetFirewallRule -InputObject $rule
        }}
    }}
}}
NetSecurity\New-NetFirewallRule -PolicyStore PersistentStore -DisplayName 'Driftless' -Group 'Driftless' -Direction Inbound -Action Allow -Program $exe -Profile Private,Public -RemoteAddress LocalSubnet | Out-Null
"#
    )
}

fn remove_script() -> String {
    format!(
        r#"{SCRIPT_HEADER}$rules = NetSecurity\Get-NetFirewallRule -PolicyStore PersistentStore -All |
    Where-Object {{ $_.Group -eq 'Driftless' }}
foreach ($rule in $rules) {{
    NetSecurity\Remove-NetFirewallRule -InputObject $rule
}}
"#
    )
}

fn change_rules(script: &str, success: fn(FirewallStatus) -> FixOutcome) -> FixOutcome {
    let Ok(_guard) = RULE_CHANGE.lock() else {
        return FixOutcome::Failed("Firewall rule change lock is unavailable".into());
    };
    match run_elevated(script) {
        Ok(true) => success(check()),
        Ok(false) => FixOutcome::Cancelled,
        Err(error) => FixOutcome::Failed(error.to_string()),
    }
}

/// Returns false when the user cancels the elevation prompt.
fn run_elevated(script: &str) -> Result<bool> {
    let _com = ComApartment::enter()?;
    // Use the system copy of Windows PowerShell, independent of the working directory and PATH.
    let mut system_dir = [0u16; 260];
    let len = unsafe { GetSystemDirectoryW(Some(&mut system_dir)) } as usize;
    if len == 0 || len >= system_dir.len() {
        return Err("Could not find the Windows system directory".into());
    }
    let mut powershell = system_dir[..len].to_vec();
    powershell.extend(r"\WindowsPowerShell\v1.0\powershell.exe".encode_utf16());
    powershell.push(0);

    let bytes: Vec<_> = script.encode_utf16().flat_map(u16::to_le_bytes).collect();
    let parameters = format!(
        "-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand {}",
        STANDARD.encode(bytes)
    );
    let parameters: Vec<_> = parameters.encode_utf16().chain([0]).collect();
    let mut execute = SHELLEXECUTEINFOW {
        cbSize: std::mem::size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI,
        lpVerb: w!("runas"),
        lpFile: PCWSTR(powershell.as_ptr()),
        lpParameters: PCWSTR(parameters.as_ptr()),
        lpDirectory: PCWSTR(system_dir.as_ptr()),
        nShow: SW_HIDE.0,
        ..Default::default()
    };
    if let Err(error) = unsafe { ShellExecuteExW(&mut execute) } {
        if error.code() == HRESULT::from_win32(ERROR_CANCELLED.0) {
            return Ok(false);
        }
        return Err(error.into());
    }
    if execute.hProcess.is_invalid() {
        return Err("Windows did not return a handle to elevated PowerShell".into());
    }
    let process = unsafe { Owned::new(execute.hProcess) };
    if unsafe { WaitForSingleObject(*process, INFINITE) } != WAIT_OBJECT_0 {
        return Err(windows::core::Error::from_thread().into());
    }
    let mut exit_code = 0;
    unsafe { GetExitCodeProcess(*process, &mut exit_code)? };
    if exit_code != 0 {
        return Err(format!("Elevated firewall command failed (exit code {exit_code})").into());
    }
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;

    const PRIVATE: i32 = NET_FW_PROFILE2_PRIVATE.0;
    const PUBLIC: i32 = NET_FW_PROFILE2_PUBLIC.0;

    fn public_firewall() -> FirewallInput {
        FirewallInput {
            active_profiles: PUBLIC,
            enabled_profiles: PUBLIC,
            default_block_profiles: PUBLIC,
            ..Default::default()
        }
    }

    #[test]
    fn accepts_matching_allow_or_allow_by_default() {
        assert_eq!(
            assess(&FirewallInput {
                allow_rule_profiles: PUBLIC,
                ..public_firewall()
            }),
            FirewallVerdict::Ok
        );
        assert_eq!(
            assess(&FirewallInput {
                default_block_profiles: 0,
                block_rule_profiles: PRIVATE,
                ..public_firewall()
            }),
            FirewallVerdict::Ok
        );
    }

    #[test]
    fn requires_allow_on_each_enabled_profile_that_blocks_by_default() {
        assert_eq!(
            assess(&FirewallInput {
                active_profiles: PRIVATE | PUBLIC,
                enabled_profiles: PRIVATE | PUBLIC,
                default_block_profiles: PRIVATE | PUBLIC,
                allow_rule_profiles: PRIVATE,
                ..Default::default()
            }),
            FirewallVerdict::NoAllowForProfile
        );
        assert_eq!(
            assess(&FirewallInput {
                active_profiles: PRIVATE | PUBLIC,
                allow_rule_profiles: PRIVATE,
                ..public_firewall()
            }),
            FirewallVerdict::NoAllowForProfile
        );
    }

    #[test]
    fn explicit_blocks_and_block_all_override_an_allow_rule() {
        assert_eq!(
            assess(&FirewallInput {
                allow_rule_profiles: PUBLIC,
                block_rule_profiles: PUBLIC,
                ..public_firewall()
            }),
            FirewallVerdict::Blocked
        );
        assert_eq!(
            assess(&FirewallInput {
                allow_rule_profiles: PUBLIC,
                block_all_inbound: true,
                ..public_firewall()
            }),
            FirewallVerdict::Blocked
        );
    }

    #[test]
    fn reports_group_policy_override() {
        assert_eq!(
            assess(&FirewallInput {
                policy_managed: true,
                ..public_firewall()
            }),
            FirewallVerdict::PolicyManaged
        );
    }

    #[test]
    fn ignores_block_rules_on_disabled_profiles() {
        assert_eq!(
            assess(&FirewallInput {
                enabled_profiles: 0,
                block_rule_profiles: PUBLIC,
                ..public_firewall()
            }),
            FirewallVerdict::Off
        );
    }

    #[test]
    fn cannot_assess_missing_profiles_or_another_firewall() {
        assert_eq!(assess(&FirewallInput::default()), FirewallVerdict::Unknown);
        assert_eq!(
            assess(&FirewallInput {
                enabled_profiles: 0,
                other_firewall_active: true,
                ..public_firewall()
            }),
            FirewallVerdict::Unknown
        );
    }

    #[test]
    fn script_quotes_program_and_scopes_firewall_changes() {
        let script = apply_script(r"C:\O'Brien\Rock’s [PC]\Driftless.exe");
        assert!(script.contains(r"$exe = 'C:\O''Brien\Rock’’s [PC]\Driftless.exe'"));
        assert!(script.contains("$rule.Direction -eq 'Inbound'"));
        assert!(script.contains("Remove-NetFirewallRule -InputObject $rule"));
        assert!(script.contains("-Direction Inbound -Action Allow -Program $exe"));
        assert!(script.contains("-Profile Private,Public -RemoteAddress LocalSubnet"));
        let script = remove_script();
        assert!(script.contains("$_.Group -eq 'Driftless'"));
        assert!(script.contains("Remove-NetFirewallRule -InputObject $rule"));
    }
}
