#!/usr/bin/env python3
"""Formal local-product ABI checks. Private synthetic directories only, no GUI."""
from legacy_swift_sources import LEGACY_LOCAL_SWIFT_ARGS
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]

def checked(args, timeout=120):
    result = subprocess.run(args, cwd=ROOT, capture_output=True, timeout=timeout)
    if result.returncode:
        # Own build diagnostics contain code locations, never decrypted data.
        if args[0] in ('cargo', 'swiftc'):
            raise RuntimeError(result.stderr.decode(errors='replace')[-6000:])
        raise RuntimeError('Formal synthetic local-product verification failed')
    return result

def main():
    cargo = shlex.split(os.environ.get('KEEPLUNE_CARGO_ARGS', ''))
    target = ROOT / 'target/local-product'
    checked(['cargo','build',*cargo,'--locked','-p','vault_native','--features','local-product','--release','--target-dir',str(target)])
    archive = target / 'release/libvault_native.a'
    symbols = checked(['nm','-gU',str(archive)]).stdout
    if any(symbol in symbols for symbol in [b'_kltf_',b'SyntheticEditCodec',b'FixtureWorkspace',b'FdFixtureState']):
        raise RuntimeError('Development code entered formal Native archive')
    if b'_kl_copy_prepare' in symbols:
        raise RuntimeError('Copy extension unexpectedly entered local-only Native archive')
    policy_binary = target / 'credential-keyfile-policy'
    checked(['swiftc','-swift-version','6','-warnings-as-errors','-parse-as-library',
             'native/apple/FileAccess.swift','foundation/harness/credential_keyfile_smoke.swift','-o',str(policy_binary)])
    if not checked([str(policy_binary)],timeout=30).stdout.startswith(b'PASS: credential keyfile rejects vault identity and managed names'):
        raise RuntimeError('Unexpected credential keyfile policy result')
    workspace_binary = target / 'recovery-workspace-smoke'
    checked(['swiftc','-swift-version','6','-warnings-as-errors','-parse-as-library',
             'native/apple/FileAccess.swift','native/apple/WriteDirectoryAccess.swift',
             'native/apple/RecoveryWorkspace.swift','foundation/harness/recovery_workspace_smoke.swift',
             '-o',str(workspace_binary)])
    workspace_result = checked([str(workspace_binary)],timeout=30)
    if not workspace_result.stdout.startswith(b'PASS: private workspace, durable source identity, fresh-process reuse, bounded bookmarks,'):
        raise RuntimeError('Unexpected private workspace probe output')
    sources = ['native/apple/FileAccess.swift','native/apple/WriteDirectoryAccess.swift','native/apple/ReadSourceBinding.swift','native/apple/LocalWriteBinding.swift','native/apple/SaveAsBinding.swift','native/apple/BackupReadScopeBinding.swift','native/apple/RecoveryWorkspace.swift','foundation/harness/legacy_recovery_retirement.swift','foundation/harness/legacy_saved_recovery_cleanup.swift','foundation/harness/legacy_editing_authorization.swift','foundation/harness/legacy_attachment_staging_cleanup.swift','foundation/harness/local_product_smoke.swift']
    binary = target / 'local-smoke'
    checked(['swiftc',*LEGACY_LOCAL_SWIFT_ARGS,'-swift-version','6','-warnings-as-errors','-parse-as-library',*sources,'-I','crates/vault_native/include',str(archive),'-o',str(binary)])
    with tempfile.TemporaryDirectory(prefix='keeplune-local-product-fixtures-') as temporary:
        paths=[]
        for mode in [None,'combo','keyfile-only','empty-combo']:
            path=Path(temporary)/(str(len(paths))+'.kdbx')
            checked(['cargo','run',*cargo,'--locked','-p','vault_kdbx','--features','dev-fixtures','--example','make_fixture','--',str(path),*([mode] if mode else [])])
            paths.append(str(path))
        output_scope_report = json.loads(checked(['python3','scripts/verify_output_scope_provider.py','--archive',str(archive),*paths]).stdout)
        if output_scope_report.get('main_abi') != 25 or output_scope_report.get('four_credentials_readonly_registration') != 'passed':
            raise RuntimeError('Output capability verification report missing')
        ownership_report = json.loads(checked(['python3','scripts/verify_editing_ownership.py','--archive',str(archive),paths[0]]).stdout)
        if ownership_report.get('reused_writer_shared_owner') != 'passed' or ownership_report.get('provisional_observer_failure') != 'passed':
            raise RuntimeError('Editing ownership verification report missing')
        with tempfile.TemporaryDirectory(prefix='recovery-mutation-fixtures-',dir=target) as mutation_work:
            mutation_paths=[]
            for i,path in enumerate(paths):
                folder=Path(mutation_work)/str(i);folder.mkdir()
                fixture=folder/'input.kdbx';fixture.write_bytes(Path(path).read_bytes())
                (folder/'.keeplune-interop-fixture').write_bytes(b'synthetic-only-v1\n')
                mutation_paths.append(str(fixture))
            mutation_report=json.loads(checked(['python3','scripts/verify_recovery_mutation_scope.py','--archive',str(archive),*mutation_paths]).stdout)
            if mutation_report.get('main_abi') != 25 or mutation_report.get('typed_finish_or_recovery_archival_invoked') is not False:
                raise RuntimeError('Recovery mutation capability verification report missing')
            copy_report=json.loads(checked(['python3','scripts/verify_recovery_copy_scope.py','--archive',str(archive),*mutation_paths]).stdout)
            if copy_report.get('main_abi') != 25 or copy_report.get('typed_finish_or_recovery_archival_invoked') is not False:
                raise RuntimeError('Recovery copy authentication capability verification report missing')
        recovery_read_report = json.loads(checked(['python3','scripts/verify_recovery_read_scope.py','--archive',str(archive),*paths]).stdout)
        if recovery_read_report.get('main_abi') != 25 or recovery_read_report.get('four_encrypted_source_registrations') != 'passed':
            raise RuntimeError('Recovery scope verification report missing')
        result=checked([str(binary),*paths],timeout=60)
        expected=b'PASS: formal local ABI1, four credential disk-recovery/save cycles, readonly refusal, Native permissions/regrant, scoped callbacks and ordinary bounded reopen\n'
        if result.stdout != expected: raise RuntimeError('Unexpected formal probe output')
    print(json.dumps({'synthetic_only':True,'main_abi':25,'owned_output_scope_provider':'passed','editing_writer_ownership':'passed','recovery_read_scope_provider':'passed','local_extension_abi':1,'four_credentials_disk_recovery_save':'passed','four_credentials_metadata_name_and_history_pruning':'passed','four_credentials_already_saved_cleanup_without_file_rewrite':'passed','unsaved_cleanup_and_changed_hash':'refused','metadata_stale_revision_and_missing_confirmation':'refused','legacy_harness_does_not_validate_typed_risk_policy':True,'typed_risk_policy_evidence':'Rust vault_native typed mutation tests; not executed by this legacy harness','private_container_and_source_map':'passed','four_credentials_explicit_draft_retirement':'passed','stale_retirement_preserves_newer_draft':'passed','cold_process_metadata_and_bookmarks':'passed','damaged_stale_or_oversize_metadata':'refused','native_permission_and_regrant':'passed','ordinary_codec_write_refusal':'passed','post_save_revoke_uncertainty':'passed','post_retirement_revoke_uncertainty':'passed','invalid_publication_count':'passed','actual_encoding_saving_cancel_cases':6,'development_symbols_excluded':True,'archive':str(archive.relative_to(ROOT)),'archive_sha256':hashlib.sha256(archive.read_bytes()).hexdigest(),'actual_app_sandbox_or_gui':False}))

if __name__=='__main__': main()
