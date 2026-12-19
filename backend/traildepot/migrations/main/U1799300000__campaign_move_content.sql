-- Moving a campaign to another customer moves its content along with it.
CREATE TRIGGER _campaigns__move_content AFTER UPDATE OF customer_id ON campaigns
  WHEN NEW.customer_id IS NOT OLD.customer_id
BEGIN
  UPDATE contents SET customer_id = NEW.customer_id WHERE campaign_id = NEW.id;
END;
