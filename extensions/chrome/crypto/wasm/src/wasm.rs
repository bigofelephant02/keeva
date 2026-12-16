//! One initiator and two message buffers per single-threaded WebAssembly instance.

use super::protocol_constants::{self, EXTENSION_ORIGIN, MAX_NOISE_BYTES};
use snow::{HandshakeState, TransportState};
use std::cell::RefCell;

const PROTOCOL: &str = "Noise_XX_25519_AESGCM_SHA256";
const MAX_PACKET: usize = MAX_NOISE_BYTES;
const MAX_QR_EDGE: usize = 320;
const MAX_QR_LUMA: usize = MAX_QR_EDGE * MAX_QR_EDGE;
const ERROR: i32 = -1;

enum Session {
    Handshake(Box<HandshakeState>),
    Transport(TransportState),
}

thread_local! {
    static SESSION: RefCell<Option<Session>> = const { RefCell::new(None) };
    static INPUT: RefCell<[u8; MAX_PACKET]> = const { RefCell::new([0; MAX_PACKET]) };
    static OUTPUT: RefCell<[u8; MAX_PACKET]> = const { RefCell::new([0; MAX_PACKET]) };
    static QR_INPUT: RefCell<[u8; MAX_QR_LUMA]> = const { RefCell::new([0; MAX_QR_LUMA]) };
}

#[link(wasm_import_module = "webcrypto")]
unsafe extern "C" {
    fn fill_random(dest: *mut u8, len: usize) -> i32;
}

#[unsafe(no_mangle)]
unsafe extern "Rust" fn __getrandom_v03_custom(
    dest: *mut u8,
    len: usize,
) -> Result<(), getrandom::Error> {
    // SAFETY: getrandom supplies a writable buffer. The host initializes all len bytes on success.
    if unsafe { fill_random(dest, len) } == 0 {
        Ok(())
    } else {
        Err(getrandom::Error::UNEXPECTED)
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn noise_input() -> *mut u8 {
    INPUT.with_borrow_mut(|buf| buf.as_mut_ptr())
}

#[unsafe(no_mangle)]
pub extern "C" fn noise_output() -> *mut u8 {
    OUTPUT.with_borrow_mut(|buf| buf.as_mut_ptr())
}

#[unsafe(no_mangle)]
pub extern "C" fn noise_open(len: usize) -> i32 {
    if len != 32 {
        return ERROR;
    }
    let handshake = INPUT.with_borrow(|buf| {
        let prologue = format!("Keeva/Chrome/v1\n{EXTENSION_ORIGIN}");
        snow::Builder::with_resolver(
            PROTOCOL.parse()?,
            Box::new(super::provider::ContributoryResolver),
        )
        .prologue(prologue.as_bytes())?
        .local_private_key(&buf[..len])?
        .build_initiator()
    });
    match handshake {
        Ok(state) => {
            SESSION.set(Some(Session::Handshake(Box::new(state))));
            0
        }
        Err(_) => ERROR,
    }
}

fn message(len: usize, write: bool) -> i32 {
    if len > MAX_PACKET {
        return ERROR;
    }
    SESSION.with_borrow_mut(|session| {
        INPUT.with_borrow(|input| {
            let input = &input[..len];
            OUTPUT.with_borrow_mut(|output| {
                let result = match (session.as_mut(), write) {
                    (Some(Session::Handshake(s)), true) => s.write_message(input, output),
                    (Some(Session::Handshake(s)), false) => s.read_message(input, output),
                    (Some(Session::Transport(s)), true) => s.write_message(input, output),
                    (Some(Session::Transport(s)), false) => s.read_message(input, output),
                    (None, _) => return ERROR,
                };
                match result {
                    Ok(n) => n as i32,
                    Err(_) => {
                        *session = None;
                        ERROR
                    }
                }
            })
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn noise_write(len: usize) -> i32 {
    message(len, true)
}

#[unsafe(no_mangle)]
pub extern "C" fn noise_read(len: usize) -> i32 {
    message(len, false)
}

#[unsafe(no_mangle)]
pub extern "C" fn noise_peer() -> i32 {
    SESSION.with_borrow(|session| {
        let Some(Session::Handshake(state)) = session else {
            return ERROR;
        };
        let Some(remote) = state.get_remote_static() else {
            return ERROR;
        };
        OUTPUT.with_borrow_mut(|out| out[..32].copy_from_slice(remote));
        32
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn noise_finish() -> i32 {
    let Some(Session::Handshake(state)) = SESSION.take() else {
        return ERROR;
    };
    let Some(remote) = state.get_remote_static() else {
        return ERROR;
    };
    OUTPUT.with_borrow_mut(|out| {
        out[..32].copy_from_slice(remote);
        out[32..64].copy_from_slice(state.get_handshake_hash());
    });
    match state.into_transport_mode() {
        Ok(transport) => {
            SESSION.set(Some(Session::Transport(transport)));
            64
        }
        Err(_) => ERROR,
    }
}

fn read_str_field<'a>(cursor: &mut &'a [u8]) -> Option<&'a str> {
    let (len_bytes, rest) = cursor.split_at_checked(2)?;
    let field_len = usize::from(u16::from_le_bytes([len_bytes[0], len_bytes[1]]));
    let (raw, tail) = rest.split_at_checked(field_len)?;
    *cursor = tail;
    std::str::from_utf8(raw).ok()
}

#[unsafe(no_mangle)]
pub extern "C" fn protocol_config() -> i32 {
    let bytes = protocol_constants::protocol_config_json().as_bytes();
    if bytes.len() > MAX_PACKET {
        return ERROR;
    }
    OUTPUT.with_borrow_mut(|out| out[..bytes.len()].copy_from_slice(bytes));
    bytes.len() as i32
}

#[unsafe(no_mangle)]
pub extern "C" fn classify_field_role(len: usize) -> i32 {
    if len > MAX_PACKET {
        return ERROR;
    }
    INPUT.with_borrow(|input| {
        let mut cursor = &input[..len];
        let Some(field_type) = read_str_field(&mut cursor) else {
            return ERROR;
        };
        let Some(autocomplete) = read_str_field(&mut cursor) else {
            return ERROR;
        };
        let Some(name_or_id) = read_str_field(&mut cursor) else {
            return ERROR;
        };
        let Some(description) = read_str_field(&mut cursor) else {
            return ERROR;
        };
        if !cursor.is_empty() {
            return ERROR;
        }
        match protocol_constants::classify_field_role(
            field_type,
            autocomplete,
            name_or_id,
            description,
        ) {
            None => 0,
            Some(role) => {
                let bytes = role.as_str().as_bytes();
                OUTPUT.with_borrow_mut(|out| out[..bytes.len()].copy_from_slice(bytes));
                bytes.len() as i32
            }
        }
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn qr_input() -> *mut u8 {
    QR_INPUT.with_borrow_mut(|buf| buf.as_mut_ptr())
}

#[unsafe(no_mangle)]
pub extern "C" fn probe_totp_qr(width: usize, height: usize) -> i32 {
    if !(16..=MAX_QR_EDGE).contains(&width) || !(16..=MAX_QR_EDGE).contains(&height) {
        return ERROR;
    }
    let len = width * height;
    QR_INPUT.with_borrow_mut(|buf| {
        let mut matched = false;
        let mut prepared =
            rqrr::PreparedImage::prepare_from_greyscale(width, height, |x, y| buf[y * width + x]);
        for grid in prepared.detect_grids() {
            if let Ok((_, text)) = grid.decode() {
                if text.starts_with("otpauth://totp/") {
                    matched = true;
                }
                let mut raw = text.into_bytes();
                raw.fill(0);
            }
        }
        buf[..len].fill(0);
        if matched { 1 } else { 0 }
    })
}
