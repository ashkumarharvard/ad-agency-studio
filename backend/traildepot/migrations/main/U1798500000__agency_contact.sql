-- Optional agency contact details, editable by the platform admin and the agency's managers.
ALTER TABLE agencies ADD COLUMN contact_name TEXT;
ALTER TABLE agencies ADD COLUMN contact_email TEXT;
ALTER TABLE agencies ADD COLUMN contact_phone TEXT;
