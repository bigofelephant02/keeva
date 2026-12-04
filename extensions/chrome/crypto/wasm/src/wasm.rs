//! One initiator and two message buffers per single-threaded WebAssembly instance.

use snow::{HandshakeState, TransportState};
use std::cell::RefCell;

const PROTOCOL: &str = "Noise_XX_25519_AESGCM_SHA256";
const PROLOGUE: &[u8] = b"Keelune/Chrome/v1\nchrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/";
const MAX_PACKET: usize = u16::MAX as usize;
const ERROR: i32 = -1;

enum Session {
    Handshake(Box<HandshakeState>),
    Transport(TransportState),
}

thread_local! {
    static SESSION: RefCell<Option<Session>> = const { RefCell::new(None) };
    static INPUT: RefCell<[u8; MAX_PACKET]> = const { RefCell::new([0; MAX_PACKET]) };
    static OUTPUT: RefCell<[u8; MAX_PACKET]> = const { RefCell::new([0; MAX_PACKET]) };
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
        snow::Builder::with_resolver(
            PROTOCOL.parse()?,
            Box::new(super::provider::ContributoryResolver),
        )
        .prologue(PROLOGUE)?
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
