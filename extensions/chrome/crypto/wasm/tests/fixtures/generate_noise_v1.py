"""Generate the public synthetic KAT with noiseprotocol==0.3.1 and cryptography==51.0.0.

Run python generate_noise_v1.py > noise-v1.json in this directory.
"""

import json
from importlib.metadata import version

from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from noise.connection import Keypair, NoiseConnection

PROTOCOL = 'Noise_XX_25519_AESGCM_SHA256'
PROLOGUE = 'Keelune/Chrome/v1\nchrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/'


def endpoint(initiator, static, ephemeral):
    conn = NoiseConnection.from_name(PROTOCOL.encode())
    if initiator:
        conn.set_as_initiator()
    else:
        conn.set_as_responder()
    conn.set_prologue(PROLOGUE.encode())
    conn.set_keypair_from_private_bytes(Keypair.STATIC, static)
    conn.set_keypair_from_private_bytes(Keypair.EPHEMERAL, ephemeral)
    conn.start_handshake()
    return conn


def main():
    # Public byte sequences, including ephemeral keys, are only used for this vector.
    client_static, client_ephemeral, host_static, host_ephemeral = (
        bytes(range(start, start + 32)) for start in (0, 32, 64, 96)
    )
    client = endpoint(True, client_static, client_ephemeral)
    host = endpoint(False, host_static, host_ephemeral)
    handshake = []
    for sender, payload in [('client', bytes.fromhex('0000000f')), ('host', bytes.fromhex('00000003')), ('client', b'')]:
        writer, reader = (client, host) if sender == 'client' else (host, client)
        ciphertext = bytes(writer.write_message(payload))
        assert reader.read_message(ciphertext) == payload
        handshake.append(dict(sender=sender, payload=payload.hex(), ciphertext=ciphertext.hex()))
    assert client.get_handshake_hash() == host.get_handshake_hash()

    transport = []
    for sender, message in [
        ('client', {'type': 'auth', 'pinned': True}),
        ('host', {'type': 'auth', 'pinned': True}),
        ('host', {'type': 'ready'}),
        ('client', {'type': 'cancel', 'requestId': 'AgICAgICAgICAgICAgICAg'}),
        ('host', {'type': 'invalidate'}),
    ]:
        writer, reader = (client, host) if sender == 'client' else (host, client)
        text = json.dumps(message, separators=(',', ':'))
        ciphertext = writer.encrypt(text.encode())
        assert reader.decrypt(ciphertext) == text.encode()
        transport.append(dict(sender=sender, json=text, ciphertext=ciphertext.hex()))
    print(json.dumps({
        'generator': 'noiseprotocol ' + version('noiseprotocol'),
        'protocol': PROTOCOL, 'prologue': PROLOGUE,
        'clientStatic': client_static.hex(), 'clientEphemeral': client_ephemeral.hex(),
        'hostStatic': host_static.hex(), 'hostEphemeral': host_ephemeral.hex(),
        'hostPublic': X25519PrivateKey.from_private_bytes(host_static).public_key().public_bytes_raw().hex(),
        'handshake': handshake, 'handshakeHash': client.get_handshake_hash().hex(), 'transport': transport,
    }, indent=2))


if __name__ == '__main__':
    main()
