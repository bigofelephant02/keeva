use snow::Builder;
use std::io::{self, BufRead, Write};

fn send(bytes: &[u8]) {
    let mut stdout = io::stdout().lock();
    for byte in bytes {
        write!(stdout, "{byte:02x}").unwrap();
    }
    writeln!(stdout).unwrap();
    stdout.flush().unwrap();
}

fn receive(input: &mut impl BufRead) -> Vec<u8> {
    let mut line = String::new();
    assert!(input.read_line(&mut line).unwrap() > 0);
    let line = line.trim_end();
    assert!(line.len().is_multiple_of(2));
    (0..line.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&line[i..i + 2], 16).unwrap())
        .collect()
}

fn main() {
    let mut input = io::stdin().lock();
    let builder = Builder::new("Noise_XX_25519_AESGCM_SHA256".parse().unwrap());
    let keys = builder.generate_keypair().unwrap();
    let mut handshake = builder
        .local_private_key(&keys.private)
        .unwrap()
        .prologue(b"Keelune/Chrome/v1\nchrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/")
        .unwrap()
        .build_responder()
        .unwrap();
    let mut buffer = [0; 65535];
    send(&keys.public);
    let len = handshake
        .read_message(&receive(&mut input), &mut buffer)
        .unwrap();
    assert_eq!(&buffer[..len], &15u32.to_be_bytes());
    let len = handshake
        .write_message(&3u32.to_be_bytes(), &mut buffer)
        .unwrap();
    send(&buffer[..len]);
    assert_eq!(
        handshake
            .read_message(&receive(&mut input), &mut buffer)
            .unwrap(),
        0
    );
    // RFC 7748 section 6.1, Alice's public key.
    let expected = "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a";
    let actual: String = handshake
        .get_remote_static()
        .unwrap()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    assert!(actual == expected, "initiator static key mismatch");
    send(handshake.get_handshake_hash());
    let mut transport = handshake.into_transport_mode().unwrap();
    let len = transport
        .read_message(&receive(&mut input), &mut buffer)
        .unwrap();
    assert!(
        &buffer[..len] == b"client request",
        "client transport payload mismatch"
    );
    let len = transport
        .write_message(b"host response", &mut buffer)
        .unwrap();
    send(&buffer[..len]);
}
