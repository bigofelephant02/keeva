#!/usr/bin/env python3
"""Fixed recovery-read GUI case; reuse unchanged independent full-content checks."""
import argparse
import json
from pathlib import Path
import verify_typed_recovery_gui as recovery
recovery.WORK=recovery.ROOT/'target/ui-acceptance/typed-recovery-read61'
recovery.FLAGS += ['none_then_ordinary_unlock','unsaved_query_prompt','external_cipher_conflict_prompt',
                   'corrupt_record_blocks_unlock','saved_record_cleanup_then_unlock','cold_reopen_confirmed']
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('operation',choices=['prepare','verify'])
    args=parser.parse_args()
    if args.operation=='verify':
        state=json.loads((recovery.WORK/'state.json').read_text())
        if state.get('faults_restored') is not True:
            raise RuntimeError('Synthetic private backup, record and original faults must be restored')
        if (recovery.WORK/'original.kdbx').read_bytes() != (recovery.WORK/'input.kdbx').read_bytes():
            raise RuntimeError('Original ciphertext capture differs')
    result=recovery.prepare() if args.operation=='prepare' else recovery.verify()
    print(json.dumps({'synthetic_only':True,'operation':args.operation,'passed':True,
                      'prepared':result.get('prepared'),'snapshot_count':result.get('snapshot_count')}))
if __name__=='__main__':main()
