//! Explicit synthetic workspace only; never linked into the product.
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let workspace = std::env::args_os()
        .nth(1)
        .ok_or("expected synthetic workspace")?;
    vault_kdbx::interop_fixture::quick_roundtrip(std::path::Path::new(&workspace))?;
    println!("Synthetic quick codec roundtrip completed; independent comparison still required.");
    Ok(())
}
