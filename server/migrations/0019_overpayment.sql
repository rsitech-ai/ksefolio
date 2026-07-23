-- Design §18.2: explicit overpayment model.
-- Excess over invoice open_amount is tracked on the settlement event;
-- invoices.payment_state becomes overpaid and open_amount may go negative.
-- Silent over-allocation remains rejected without allowOverpayment.

alter table settlement_events
    add column excess_amount numeric(18, 2) not null default 0
        check (excess_amount >= 0);
