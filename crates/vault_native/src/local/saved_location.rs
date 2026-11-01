//! Exact post-save metadata authority. No plaintext projections or file IO.
use super::*;
fn get(owner: u64, writer: u64, token: KlSessionToken) -> Result<Arc<Context>, Status> {
    let c = context(owner, writer)?;
    if c.token
        != (SessionToken {
            handle: token.handle,
            epoch: token.epoch,
        })
    {
        return Err(Status::StaleEpoch);
    }
    same_owner(&c, writer)?;
    Ok(c)
}
fn same_owner(c: &Arc<Context>, writer: u64) -> Result<(), Status> {
    if !Arc::ptr_eq(&hosts().get(c.host_handle).map_err(Status::from)?, &c.host)
        || !Arc::ptr_eq(&context(c.host_handle, writer)?, c)
    {
        return Err(Status::InvalidHandle);
    }
    Ok(())
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_saved_location_check(
    owner: u64,
    writer: u64,
    token: KlSessionToken,
    authority: u64,
    revision: u64,
) -> u32 {
    guard(|| {
        let c = get(owner, writer, token)?;
        c.host
            .check_saved_location(c.token, c.binding, authority, revision)
            .map_err(Status::from)?;
        same_owner(&c, writer)
    })
}
/// # Safety
/// Action/context remain valid through this synchronous call and must not unwind.
/// Action performs only a sealed namespace publication behind the native grant
/// fence; never IO/hash/KDF/wait or a recursive Core call. No pointer is retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_saved_location_publish(
    owner: u64,
    writer: u64,
    token: KlSessionToken,
    authority: u64,
    revision: u64,
    action: Option<Action>,
    action_context: *mut c_void,
) -> u32 {
    guard(|| {
        let action = action.ok_or(Status::InvalidArgument)?;
        let c = get(owner, writer, token)?;
        c.host
            .publish_saved_location(c.token, c.binding, authority, revision, || {
                // Registry identity is also checked under the lifecycle fence;
                // retiring a platform context cannot authorize a cached Arc later.
                same_owner(&c, writer)?;
                backup_read::raw_status(unsafe { action(action_context) })
            })
            .map_err(Status::from)?
    })
}

#[cfg(test)]
#[path = "saved_location_tests.rs"]
mod tests;
