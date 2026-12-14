use std::collections::VecDeque;

use super::{DiagnosticOp, Token};

struct Receipt {
    token: Token,
    op: DiagnosticOp,
    op_id: u64,
    vault_id: Option<String>,
}

/// Correlation only. Eviction never affects authority or platform resource cleanup.
#[derive(Default)]
pub(super) struct ReceiptDiagnostics(VecDeque<Receipt>);

impl ReceiptDiagnostics {
    pub(super) fn remember(
        &mut self,
        token: Token,
        op: DiagnosticOp,
        op_id: u64,
        vault_id: Option<String>,
    ) {
        const CAPACITY: usize = 64;
        if self.0.len() == CAPACITY {
            self.0.pop_front();
        }
        self.0.push_back(Receipt {
            token,
            op,
            op_id,
            vault_id,
        });
    }

    pub(super) fn operation(&self, token: Token) -> Option<DiagnosticOp> {
        self.0
            .iter()
            .find(|receipt| receipt.token == token)
            .map(|receipt| receipt.op)
    }

    pub(super) fn take(&mut self, token: Token, op: DiagnosticOp) -> Option<(u64, Option<String>)> {
        let at = self
            .0
            .iter()
            .position(|receipt| receipt.token == token && receipt.op == op)?;
        let receipt = self.0.remove(at)?;
        Some((receipt.op_id, receipt.vault_id))
    }
}
