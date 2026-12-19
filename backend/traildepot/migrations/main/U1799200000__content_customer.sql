-- Content belongs to an agency customer and may be used by any of that customer's campaigns.
-- Campaign content always takes its campaign's customer.
ALTER TABLE contents ADD COLUMN customer_id INTEGER REFERENCES customers(id) ON DELETE SET NULL;
UPDATE contents SET customer_id = (SELECT customer_id FROM campaigns WHERE id = contents.campaign_id)
  WHERE campaign_id IS NOT NULL;
CREATE INDEX _contents__customer ON contents (customer_id, created);

CREATE TRIGGER _contents__customer_insert AFTER INSERT ON contents WHEN NEW.campaign_id IS NOT NULL
BEGIN
  UPDATE contents SET customer_id = (SELECT customer_id FROM campaigns WHERE id = NEW.campaign_id)
    WHERE id = NEW.id;
END;
CREATE TRIGGER _contents__customer_update AFTER UPDATE OF campaign_id, customer_id ON contents
  WHEN NEW.campaign_id IS NOT NULL
BEGIN
  UPDATE contents SET customer_id = (SELECT customer_id FROM campaigns WHERE id = NEW.campaign_id)
    WHERE id = NEW.id;
END;
