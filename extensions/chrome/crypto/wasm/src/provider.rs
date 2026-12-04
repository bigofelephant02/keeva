use snow::{
    Error,
    params::{CipherChoice, DHChoice, HashChoice},
    resolvers::{CryptoResolver, DefaultResolver},
    types::{Cipher, Dh, Hash, Random},
};
use subtle::ConstantTimeEq;

/// Both static and ephemeral key objects are constructed through this resolver.
/// Keep snow's primitives and reject noncontributory X25519 before Noise MixKey.
pub(super) struct ContributoryResolver;

impl CryptoResolver for ContributoryResolver {
    fn resolve_rng(&self) -> Option<Box<dyn Random>> {
        DefaultResolver.resolve_rng()
    }

    fn resolve_dh(&self, choice: &DHChoice) -> Option<Box<dyn Dh>> {
        if *choice != DHChoice::Curve25519 {
            return None;
        }
        Some(Box::new(ContributoryDh(
            DefaultResolver.resolve_dh(choice)?,
        )))
    }

    fn resolve_hash(&self, choice: &HashChoice) -> Option<Box<dyn Hash>> {
        DefaultResolver.resolve_hash(choice)
    }

    fn resolve_cipher(&self, choice: &CipherChoice) -> Option<Box<dyn Cipher>> {
        DefaultResolver.resolve_cipher(choice)
    }
}

struct ContributoryDh(Box<dyn Dh>);

impl Dh for ContributoryDh {
    fn name(&self) -> &'static str {
        self.0.name()
    }
    fn pub_len(&self) -> usize {
        self.0.pub_len()
    }
    fn priv_len(&self) -> usize {
        self.0.priv_len()
    }
    fn set(&mut self, private: &[u8]) {
        self.0.set(private);
    }
    fn generate(&mut self, random: &mut dyn Random) -> Result<(), Error> {
        self.0.generate(random)
    }
    fn pubkey(&self) -> &[u8] {
        self.0.pubkey()
    }
    fn privkey(&self) -> &[u8] {
        self.0.privkey()
    }

    fn dh(&self, peer: &[u8], output: &mut [u8]) -> Result<(), Error> {
        let shared = output.get_mut(..32).ok_or(Error::Dh)?;
        // Snow passes fixed-size padded public-key buffers to the resolver.
        let point = peer.get(..32).ok_or(Error::Dh)?;
        self.0.dh(point, shared)?;
        if bool::from(shared.ct_eq(&[0; 32])) {
            return Err(Error::Dh);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_static_and_ephemeral_keys_reject_noncontributory_peers() {
        let provider = ContributoryResolver;
        let mut static_key = provider.resolve_dh(&DHChoice::Curve25519).unwrap();
        static_key.set(&[42; 32]);
        let mut ephemeral_key = provider.resolve_dh(&DHChoice::Curve25519).unwrap();
        ephemeral_key
            .generate(&mut *provider.resolve_rng().unwrap())
            .unwrap();
        let mut one = [0; 32];
        one[0] = 1;
        let mut noncanonical_zero = [0; 32];
        noncanonical_zero[31] = 0x80;
        for key in [static_key, ephemeral_key] {
            for peer in [[0; 32], one, noncanonical_zero] {
                let mut output = [0xaa; 64];
                assert!(matches!(key.dh(&peer, &mut output), Err(Error::Dh)));
            }
        }
    }
}
