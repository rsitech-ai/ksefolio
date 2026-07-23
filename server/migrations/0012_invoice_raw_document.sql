-- Link invoices to content-addressed raw FA(3)/XML in object storage.
-- raw_documents already has RLS; invoices already has RLS. No new tenant table.

alter table invoices
    add column raw_document_id uuid references raw_documents (id);

create index invoices_raw_document_idx
    on invoices (organization_id, raw_document_id)
    where raw_document_id is not null;
