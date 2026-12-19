-- Unfinished "Connect account" flows of a deleted customer must not attach to a later customer
-- that reuses its id.
CREATE TRIGGER _customers__drop_oauth_states AFTER DELETE ON customers
BEGIN
  DELETE FROM oauth_states WHERE customer_id = OLD.id;
END;
