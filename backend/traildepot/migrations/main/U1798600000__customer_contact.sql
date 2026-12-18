-- Optional customer contact details. Only the agency's managers (and the platform admin) can read
-- them, through customer_contacts_view; customers_view, which artists read, does not include them.
ALTER TABLE customers ADD COLUMN contact_name TEXT;
ALTER TABLE customers ADD COLUMN contact_email TEXT;
ALTER TABLE customers ADD COLUMN contact_phone TEXT;

CREATE VIEW customer_contacts_view AS
  SELECT id, agency_id, contact_name, contact_email, contact_phone FROM customers;
