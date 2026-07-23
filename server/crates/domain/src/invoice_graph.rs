//! Immutable invoice relation graph and economic group balances.

use crate::money::{CurrencyCode, Money, MoneyError};
use rust_decimal::Decimal;
use serde::{Deserialize, Serialize};
use thiserror::Error;
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum InvoiceRelationKind {
    Corrects,
    Advances,
    Finalizes,
    ReplacesOfflineDocument,
    Other(String),
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct InvoiceRelation {
    pub from: Uuid,
    pub to: Uuid,
    pub kind: InvoiceRelationKind,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvoiceDocument {
    pub id: Uuid,
    pub signed_gross: Money,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EconomicBalance {
    Amount(Money),
    RequiresValuation,
}

#[derive(Debug, Error, PartialEq, Eq)]
pub enum GraphError {
    #[error("self-link is not allowed")]
    SelfLink,
    #[error("cycle detected")]
    CycleDetected,
    #[error("currency incompatible across group")]
    CurrencyIncompatible,
    #[error(transparent)]
    Money(#[from] MoneyError),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvoiceEconomicGroup {
    documents: Vec<InvoiceDocument>,
    relations: Vec<InvoiceRelation>,
    balance: EconomicBalance,
}

impl InvoiceEconomicGroup {
    pub fn build(
        documents: impl IntoIterator<Item = InvoiceDocument>,
        relations: impl IntoIterator<Item = InvoiceRelation>,
    ) -> Result<Self, GraphError> {
        let documents: Vec<_> = documents.into_iter().collect();
        let relations: Vec<_> = relations.into_iter().collect();
        for rel in &relations {
            if rel.from == rel.to {
                return Err(GraphError::SelfLink);
            }
        }
        detect_cycle(&documents, &relations)?;
        let balance = compute_balance(&documents)?;
        Ok(Self {
            documents,
            relations,
            balance,
        })
    }

    pub fn document_balance(&self) -> &EconomicBalance {
        &self.balance
    }

    pub fn documents(&self) -> &[InvoiceDocument] {
        &self.documents
    }
}

fn compute_balance(documents: &[InvoiceDocument]) -> Result<EconomicBalance, GraphError> {
    if documents.is_empty() {
        return Ok(EconomicBalance::Amount(Money::new(
            Decimal::ZERO,
            CurrencyCode::parse("PLN").unwrap(),
        )));
    }
    let currency = documents[0].signed_gross.currency();
    if documents
        .iter()
        .any(|d| d.signed_gross.currency() != currency)
    {
        return Ok(EconomicBalance::RequiresValuation);
    }
    let mut total = Money::new(Decimal::ZERO, currency);
    for doc in documents {
        total = total.checked_add(doc.signed_gross)?;
    }
    Ok(EconomicBalance::Amount(total))
}

fn detect_cycle(
    documents: &[InvoiceDocument],
    relations: &[InvoiceRelation],
) -> Result<(), GraphError> {
    use std::collections::{HashMap, HashSet};
    let ids: HashSet<_> = documents.iter().map(|d| d.id).collect();
    let mut adj: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    for rel in relations {
        if ids.contains(&rel.from) && ids.contains(&rel.to) {
            adj.entry(rel.from).or_default().push(rel.to);
        }
    }
    let mut visiting = HashSet::new();
    let mut visited = HashSet::new();
    fn dfs(
        node: Uuid,
        adj: &HashMap<Uuid, Vec<Uuid>>,
        visiting: &mut HashSet<Uuid>,
        visited: &mut HashSet<Uuid>,
    ) -> Result<(), GraphError> {
        if visited.contains(&node) {
            return Ok(());
        }
        if !visiting.insert(node) {
            return Err(GraphError::CycleDetected);
        }
        if let Some(next) = adj.get(&node) {
            for n in next {
                dfs(*n, adj, visiting, visited)?;
            }
        }
        visiting.remove(&node);
        visited.insert(node);
        Ok(())
    }
    for id in ids {
        dfs(id, &adj, &mut visiting, &mut visited)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn money(amount: i64) -> Money {
        Money::new(Decimal::new(amount, 0), CurrencyCode::parse("PLN").unwrap())
    }

    #[test]
    fn a_negative_correction_reduces_group_balance_without_mutating_original() {
        let original_id = Uuid::from_u128(1);
        let correction_id = Uuid::from_u128(2);
        let original = InvoiceDocument {
            id: original_id,
            signed_gross: money(1000),
        };
        let correction = InvoiceDocument {
            id: correction_id,
            signed_gross: money(-200),
        };
        let group = InvoiceEconomicGroup::build(
            [original.clone(), correction],
            [InvoiceRelation {
                from: correction_id,
                to: original_id,
                kind: InvoiceRelationKind::Corrects,
            }],
        )
        .unwrap();
        match group.document_balance() {
            EconomicBalance::Amount(m) => assert_eq!(m.amount(), Decimal::new(800, 0)),
            EconomicBalance::RequiresValuation => panic!("expected amount"),
        }
        assert_eq!(original.signed_gross.amount(), Decimal::new(1000, 0));
    }

    #[test]
    fn cycles_are_rejected() {
        let a = Uuid::from_u128(1);
        let b = Uuid::from_u128(2);
        let docs = [
            InvoiceDocument {
                id: a,
                signed_gross: money(1),
            },
            InvoiceDocument {
                id: b,
                signed_gross: money(1),
            },
        ];
        let rels = [
            InvoiceRelation {
                from: a,
                to: b,
                kind: InvoiceRelationKind::Corrects,
            },
            InvoiceRelation {
                from: b,
                to: a,
                kind: InvoiceRelationKind::Corrects,
            },
        ];
        assert!(matches!(
            InvoiceEconomicGroup::build(docs, rels),
            Err(GraphError::CycleDetected)
        ));
    }
}
