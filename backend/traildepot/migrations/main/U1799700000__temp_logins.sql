-- Logins a manager created with a temporary password. While the user's password_hash still equals
-- the one recorded here, the account must set its own password before it can join an agency.
CREATE TABLE temp_logins (
  user          BLOB PRIMARY KEY NOT NULL REFERENCES _user(id) ON DELETE CASCADE,
  password_hash TEXT NOT NULL,
  created       INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
