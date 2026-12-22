-- Agency names only, so an invited user can see which agency invited them before joining.
CREATE VIEW agency_names_view AS SELECT id, name FROM agencies;
