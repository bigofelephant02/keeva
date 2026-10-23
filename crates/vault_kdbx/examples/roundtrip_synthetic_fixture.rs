//! Fixed-credential, marked-workspace development probe; no production writer.
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let workspace = std::env::args_os()
        .nth(1)
        .ok_or("expected synthetic workspace")?;
    let profile = std::env::args().nth(2).unwrap_or_else(|| "preserve".into());
    let mode = std::env::args().nth(3).unwrap_or_else(|| "password".into());
    vault_kdbx::interop_fixture::roundtrip(std::path::Path::new(&workspace), &profile, &mode)?;
    println!(
        "Synthetic codec roundtrip completed; preservation remains to be checked independently."
    );
    Ok(())
}
