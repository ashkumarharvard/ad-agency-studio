#!/usr/bin/env python3
"""Generates traildepot/config.textproto with the record APIs and access rules."""
import json
import pathlib

ADMIN = "EXISTS(SELECT 1 FROM _user WHERE id = _USER_.id AND admin = 1)"
MY_EMAIL = "(SELECT email FROM _user WHERE id = _USER_.id)"
# The user still has the temporary password a manager set (see temp_logins).
TEMP_PASSWORD = ("EXISTS(SELECT 1 FROM temp_logins t JOIN _user u ON u.id = t.user"
                 " WHERE t.user = _USER_.id AND u.password_hash = t.password_hash)")


def member(agency):
    return f"EXISTS(SELECT 1 FROM members WHERE user = _USER_.id AND agency_id = {agency})"


def manager(agency):
    return (f"EXISTS(SELECT 1 FROM members WHERE user = _USER_.id AND agency_id = {agency}"
            " AND role = 'manager')")


# Usage rows are an outbox: created 'started' before OpenRouter is called, completed once by the
# author, then frozen. Billing checks and content links are written only by the server.
USAGE_IDENTITY = ["agency_id", "customer_id", "campaign_id", "user", "user_email", "kind", "model",
                  "prompt", "request", "estimated_cost", "created"]
USAGE_RESULT = ["status", "prompt_tokens", "completion_tokens", "total_tokens", "cost", "generation_id",
                "job_id", "error"]
USAGE_SERVER = ["content_id", "billed_cost", "verified_at", "check_attempts", "updated"]
AGENCY_SERVER = ["subscription_status", "paid_until", "monthly_fee", "stripe_customer_id",
                 "stripe_subscription_id", "cancel_at_period_end", "stripe_price_id"]


CUSTOMER_SERVER = ["openrouter_usage_month", "openrouter_usage_total", "openrouter_limit",
                   "openrouter_limit_remaining", "openrouter_checked_at", "openrouter_check_error"]


def all_null(cols, side="_REQ_"):
    return " AND ".join(f"{side}.{c} IS NULL" for c in cols)


def zero(cols):
    return " AND ".join(f"COALESCE(_REQ_.{c}, 0) = 0" for c in cols)


def customer_of(customer, agency):
    return f"EXISTS(SELECT 1 FROM customers cu WHERE cu.id = {customer} AND cu.agency_id = {agency})"


# A campaign with a budget accepts a generation only while its estimate fits what is left.
WITHIN_BUDGET = ("(_REQ_.campaign_id IS NULL OR NOT EXISTS(SELECT 1 FROM campaign_spend_view b"
                 " WHERE b.id = _REQ_.campaign_id AND b.budget_usd IS NOT NULL"
                 " AND (b.spent_usd >= b.budget_usd"
                 " OR b.spent_usd + COALESCE(_REQ_.estimated_cost, 0) > b.budget_usd + 1e-9)))")


def same_agency():
    return "(_REQ_.agency_id IS NULL OR _REQ_.agency_id = _ROW_.agency_id)"


APIS = [
    dict(name="me", table="me_view", acl=["READ"], read="_ROW_.id = _USER_.id"),
    dict(name="agencies", table="agencies", acl=["CREATE", "READ", "UPDATE", "DELETE"],
         create=ADMIN,
         read=f"{ADMIN} OR {member('_ROW_.id')}",
         update=f"{ADMIN} OR ({manager('_ROW_.id')} AND {all_null(AGENCY_SERVER)})",
         delete=ADMIN),
    dict(name="agency_names", table="agency_names_view", acl=["READ"],
         read=(f"{ADMIN} OR {member('_ROW_.id')} OR EXISTS(SELECT 1 FROM invites WHERE invites.agency_id = _ROW_.id"
               f" AND invites.email = {MY_EMAIL} AND invites.accepted = 0)")),
    dict(name="invites", table="invites", acl=["CREATE", "READ", "DELETE"],
         create=(f"_REQ_.invited_by = _USER_.id AND (({ADMIN} AND _REQ_.role = 'manager')"
                 f" OR ({manager('_REQ_.agency_id')} AND _REQ_.role = 'artist'))"),
         read=f"{ADMIN} OR {manager('_ROW_.agency_id')} OR _ROW_.email = {MY_EMAIL}",
         delete=f"{ADMIN} OR ({manager('_ROW_.agency_id')} AND _ROW_.role = 'artist')"),
    dict(name="members", table="members", acl=["CREATE", "READ", "UPDATE", "DELETE"],
         create=(f"_REQ_.user = _USER_.id AND _REQ_.email = {MY_EMAIL} AND EXISTS(SELECT 1 FROM invites"
                 " WHERE invites.agency_id = _REQ_.agency_id AND invites.email = _REQ_.email"
                 f" AND invites.role = _REQ_.role AND invites.accepted = 0) AND NOT {TEMP_PASSWORD}"),
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}",
         update=("_ROW_.user = _USER_.id AND _REQ_.role IS NULL AND _REQ_.agency_id IS NULL"
                 " AND _REQ_.user IS NULL AND _REQ_.email IS NULL"),
         delete=f"{ADMIN} OR ({manager('_ROW_.agency_id')} AND _ROW_.role = 'artist')"),
    # Write-only: Meta/TikTok app secrets are never returned to the app; it reads customers_view.
    dict(name="customers", table="customers", acl=["CREATE", "UPDATE", "DELETE"],
         create=f"_REQ_.created_by = _USER_.id AND {manager('_REQ_.agency_id')} AND {all_null(CUSTOMER_SERVER)}",
         update=f"{manager('_ROW_.agency_id')} AND {same_agency()} AND {all_null(CUSTOMER_SERVER)}",
         delete=manager("_ROW_.agency_id")),
    # Members need the customer's OpenRouter key to generate (the app calls OpenRouter directly).
    dict(name="customer_keys_view", table="customer_keys_view", acl=["READ"],
         read=member("_ROW_.agency_id")),
    dict(name="customers_view", table="customers_view", acl=["READ"],
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}"),
    dict(name="customer_contacts_view", table="customer_contacts_view", acl=["READ"],
         read=f"{ADMIN} OR {manager('_ROW_.agency_id')}"),
    dict(name="campaigns", table="campaigns", acl=["CREATE", "READ", "UPDATE", "DELETE"],
         create=(f"_REQ_.created_by = _USER_.id AND {manager('_REQ_.agency_id')}"
                 f" AND {customer_of('_REQ_.customer_id', '_REQ_.agency_id')}"),
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}",
         update=(f"{manager('_ROW_.agency_id')} AND {same_agency()} AND (_REQ_.customer_id IS NULL"
                 " OR _REQ_.customer_id = _ROW_.customer_id"
                 f" OR {customer_of('_REQ_.customer_id', '_ROW_.agency_id')}"
                 # Queued posts of the campaign or its content must stay on the new customer's accounts.
                 " AND NOT EXISTS(SELECT 1 FROM schedules sc JOIN social_accounts sa ON sa.id = sc.social_account_id"
                 " LEFT JOIN contents ct ON ct.id = sc.content_id"
                 " WHERE (sc.campaign_id = _ROW_.id OR ct.campaign_id = _ROW_.id)"
                 " AND sc.status IN ('scheduled', 'publishing', 'failed')"
                 " AND sa.customer_id IS NOT _REQ_.customer_id))"),
         delete=manager("_ROW_.agency_id")),
    dict(name="campaign_spend_view", table="campaign_spend_view", acl=["READ"],
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}"),
    dict(name="campaign_artists", table="campaign_artists", acl=["CREATE", "READ", "DELETE"],
         create=(f"{manager('_REQ_.agency_id')} AND EXISTS(SELECT 1 FROM campaigns c"
                 " WHERE c.id = _REQ_.campaign_id AND c.agency_id = _REQ_.agency_id)"
                 " AND EXISTS(SELECT 1 FROM members m WHERE m.user = _REQ_.user"
                 " AND m.agency_id = _REQ_.agency_id)"),
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}",
         delete=manager("_ROW_.agency_id")),
    dict(name="contents", table="contents", acl=["CREATE", "READ", "UPDATE", "DELETE"],
         create=(f"_REQ_.user = _USER_.id AND {member('_REQ_.agency_id')} AND (_REQ_.campaign_id IS NULL"
                 " OR EXISTS(SELECT 1 FROM campaigns c WHERE c.id = _REQ_.campaign_id"
                 f" AND c.agency_id = _REQ_.agency_id AND ({manager('c.agency_id')}"
                 " OR EXISTS(SELECT 1 FROM campaign_artists ca WHERE ca.campaign_id = c.id"
                 " AND ca.user = _USER_.id))))"
                 # Every item belongs to a customer, directly or through its campaign.
                 f" AND ((_REQ_.campaign_id IS NOT NULL AND _REQ_.customer_id IS NULL)"
                 f" OR {customer_of('_REQ_.customer_id', '_REQ_.agency_id')})"
                 # Saving a generation links its own unlinked usage row (see _contents__link_usage).
                 " AND (_REQ_.usage_id IS NULL OR EXISTS(SELECT 1 FROM usage_records u"
                 " WHERE u.id = _REQ_.usage_id AND u.user = _USER_.id AND u.agency_id = _REQ_.agency_id"
                 " AND u.status = 'succeeded' AND u.content_id IS NULL))"),
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}",
         update=(f"(_ROW_.user = _USER_.id OR {manager('_ROW_.agency_id')}) AND {same_agency()}"
                 " AND (_REQ_.user IS NULL OR _REQ_.user = _ROW_.user) AND _REQ_.usage_id IS NULL"
                 " AND (_REQ_.customer_id IS NULL OR _REQ_.customer_id IS _ROW_.customer_id"
                 f" OR {customer_of('_REQ_.customer_id', '_ROW_.agency_id')}"
                 # Queued posts must stay on the new customer's accounts.
                 " AND NOT EXISTS(SELECT 1 FROM schedules sc JOIN social_accounts sa ON sa.id = sc.social_account_id"
                 " WHERE sc.content_id = _ROW_.id AND sc.status IN ('scheduled', 'publishing', 'failed')"
                 " AND sa.customer_id IS NOT _REQ_.customer_id))"
                 " AND (_REQ_.campaign_id IS NULL OR _REQ_.campaign_id IS _ROW_.campaign_id"
                 " OR EXISTS(SELECT 1 FROM campaigns c"
                 " WHERE c.id = _REQ_.campaign_id AND c.agency_id = _ROW_.agency_id"
                 " AND NOT EXISTS(SELECT 1 FROM schedules sc JOIN social_accounts sa ON sa.id = sc.social_account_id"
                 " WHERE sc.content_id = _ROW_.id AND sc.status IN ('scheduled', 'publishing', 'failed')"
                 " AND sa.customer_id IS NOT c.customer_id)))"),
         delete=f"_ROW_.user = _USER_.id OR {manager('_ROW_.agency_id')}"),
    dict(name="usage_records", table="usage_records", acl=["CREATE", "READ", "UPDATE"],
         create=(f"_REQ_.user = _USER_.id AND {member('_REQ_.agency_id')} AND _REQ_.status = 'started'"
                 f" AND {customer_of('_REQ_.customer_id', '_REQ_.agency_id')}"
                 " AND (_REQ_.campaign_id IS NULL OR EXISTS(SELECT 1 FROM campaigns c"
                 " WHERE c.id = _REQ_.campaign_id AND c.agency_id = _REQ_.agency_id"
                 " AND c.customer_id = _REQ_.customer_id))"
                 f" AND (_REQ_.campaign_id IS NULL OR {manager('_REQ_.agency_id')}"
                 " OR EXISTS(SELECT 1 FROM campaign_artists ca WHERE ca.campaign_id = _REQ_.campaign_id"
                 " AND ca.user = _USER_.id))"
                 f" AND {WITHIN_BUDGET}"
                 f" AND {zero(['prompt_tokens', 'completion_tokens', 'total_tokens', 'cost'])}"
                 f" AND {all_null(['generation_id', 'job_id', 'error', 'created'] + USAGE_SERVER)}"),
         read=f"_ROW_.user = _USER_.id OR {manager('_ROW_.agency_id')} OR {ADMIN}",
         # The author completes a started row once (result, cost, job id); afterwards only dismisses it.
         update=(f"_ROW_.user = _USER_.id AND {all_null(USAGE_IDENTITY + USAGE_SERVER)}"
                 " AND (_ROW_.status = 'started' AND (_REQ_.status IS NULL"
                 " OR _REQ_.status IN ('started', 'succeeded', 'failed'))"
                 f" OR {all_null(USAGE_RESULT)})")),
    # Write-only: tokens are never returned to the app; it reads social_accounts_view.
    dict(name="social_accounts", table="social_accounts",
         acl=["CREATE", "UPDATE", "DELETE"],
         create=(f"_REQ_.created_by = _USER_.id AND {manager('_REQ_.agency_id')}"
                 f" AND {customer_of('_REQ_.customer_id', '_REQ_.agency_id')}"),
         update=(f"{manager('_ROW_.agency_id')} AND {same_agency()} AND (_REQ_.customer_id IS NULL"
                 f" OR {customer_of('_REQ_.customer_id', '_ROW_.agency_id')})"),
         delete=manager("_ROW_.agency_id")),
    dict(name="social_accounts_view", table="social_accounts_view", acl=["READ"],
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}"),
    dict(name="schedules", table="schedules", acl=["CREATE", "READ", "UPDATE", "DELETE"],
         create=(f"_REQ_.created_by = _USER_.id AND {member('_REQ_.agency_id')}"
                 " AND EXISTS(SELECT 1 FROM contents c WHERE c.id = _REQ_.content_id"
                 " AND c.agency_id = _REQ_.agency_id)"
                 " AND EXISTS(SELECT 1 FROM social_accounts s WHERE s.id = _REQ_.social_account_id"
                 " AND s.agency_id = _REQ_.agency_id)"
                 # A customer's content only goes to that customer's accounts and campaigns.
                 " AND NOT EXISTS(SELECT 1 FROM contents c JOIN social_accounts s ON s.id = _REQ_.social_account_id"
                 " WHERE c.id = _REQ_.content_id AND c.customer_id IS NOT NULL"
                 " AND c.customer_id IS NOT s.customer_id)"
                 " AND (_REQ_.campaign_id IS NULL OR EXISTS(SELECT 1 FROM campaigns cp"
                 " JOIN social_accounts s ON s.id = _REQ_.social_account_id"
                 " WHERE cp.id = _REQ_.campaign_id AND cp.agency_id = _REQ_.agency_id"
                 " AND cp.customer_id = s.customer_id))"
                 " AND (_REQ_.status IS NULL OR _REQ_.status = 'scheduled')"
                 " AND _REQ_.external_post_id IS NULL AND _REQ_.posted_at IS NULL"
                 " AND _REQ_.attempted_at IS NULL"),
         read=f"{ADMIN} OR {member('_ROW_.agency_id')}",
         # Users may reschedule, retry or cancel; only the publishing job sets other states.
         # Managers approve or reject; authors may resubmit, but can't touch a post once approved.
         update=(f"{same_agency()} AND _ROW_.status NOT IN ('publishing', 'posted')"
                 " AND (_REQ_.status IS NULL OR _REQ_.status IN ('scheduled', 'cancelled'))"
                 " AND _REQ_.external_post_id IS NULL AND _REQ_.posted_at IS NULL"
                 " AND _REQ_.attempted_at IS NULL AND _REQ_.reviewed_at IS NULL"
                 " AND _REQ_.content_id IS NULL AND _REQ_.social_account_id IS NULL"
                 " AND _REQ_.campaign_id IS NULL"
                 f" AND (({manager('_ROW_.agency_id')}"
                 " AND (_REQ_.approval IS NULL AND _REQ_.reviewed_by IS NULL"
                 " OR _REQ_.approval IN ('approved', 'rejected') AND _REQ_.reviewed_by = _USER_.id))"
                 " OR (_ROW_.created_by = _USER_.id"
                 " AND (_REQ_.approval IS NULL OR _REQ_.approval = 'pending')"
                 " AND _REQ_.reviewed_by IS NULL AND _REQ_.review_note IS NULL"
                 " AND _ROW_.approval != 'approved'))"),
         delete=(f"{manager('_ROW_.agency_id')}"
                 " OR (_ROW_.created_by = _USER_.id AND _ROW_.approval != 'approved')")),
    dict(name="feedback", table="feedback", acl=["CREATE", "READ", "DELETE"],
         create=f"_REQ_.user = _USER_.id AND {member('_REQ_.agency_id')}",
         # Feedback is for the platform admin only; its authors can't read it back.
         read=ADMIN,
         delete=ADMIN),
    dict(name="payments", table="payments", acl=["CREATE", "READ", "UPDATE", "DELETE"],
         create=(f"_REQ_.created_by = _USER_.id AND {manager('_REQ_.agency_id')}"
                 " AND (_REQ_.status IS NULL OR _REQ_.status = 'pending')"),
         read=f"{ADMIN} OR {manager('_ROW_.agency_id')}",
         update=ADMIN,
         delete=ADMIN),
    # Write-only: secrets are never returned to the app; admins read the masked view.
    dict(name="platform_settings", table="platform_settings", acl=["UPDATE"],
         update=(f"{ADMIN} AND (_REQ_.id IS NULL OR _REQ_.id = 1) AND _REQ_.media_secret IS NULL")),
    dict(name="platform_settings_view", table="platform_settings_view", acl=["READ"], read=ADMIN),
    # Every signed-in user may read the approved model list; only admins edit it.
    dict(name="model_filters", table="model_filters", acl=["CREATE", "READ", "DELETE"],
         create=ADMIN, delete=ADMIN),
    # Managers announce to their agency, the admin to everyone (no agency); readers
    # receive them live via subscriptions. Authors remove their own; the admin any.
    dict(name="announcements", table="announcements", acl=["CREATE", "READ", "DELETE"],
         subscriptions=True,
         create=(f"_REQ_.author = _USER_.id AND _REQ_.author_email = {MY_EMAIL}"
                 f" AND _REQ_.created IS NULL AND ((_REQ_.agency_id IS NULL AND {ADMIN})"
                 f" OR (_REQ_.agency_id IS NOT NULL AND {manager('_REQ_.agency_id')}))"),
         read=f"{ADMIN} OR _ROW_.agency_id IS NULL OR {member('_ROW_.agency_id')}",
         delete=f"{ADMIN} OR _ROW_.author = _USER_.id"),
    dict(name="announcement_reads", table="announcement_reads", acl=["CREATE", "READ", "UPDATE"],
         create="_REQ_.user = _USER_.id",
         read="_ROW_.user = _USER_.id",
         update="_ROW_.user = _USER_.id AND (_REQ_.user IS NULL OR _REQ_.user = _USER_.id)"),
]

RULES = {"create": "create_access_rule", "read": "read_access_rule",
         "update": "update_access_rule", "delete": "delete_access_rule"}


def render_api(api):
    lines = ["  {", f'    name: "{api["name"]}"', f'    table_name: "{api["table"]}"',
             f'    acl_authenticated: [{", ".join(api["acl"])}]']
    if api.get("subscriptions"):
        lines.append("    enable_subscriptions: true")
    for key, field in RULES.items():
        if key in api:
            lines.append(f"    {field}: {json.dumps(api[key])}")
    lines.append("  }")
    return "\n".join(lines)


def main():
    apis = ",\n".join(render_api(a) for a in APIS)
    config = f"""# Generated by backend/scripts/gen_config.py. Edit the script, not this file.
#
# Schema: https://github.com/trailbaseio/trailbase/blob/main/crates/core/proto/config.proto
email {{}}
server {{
  application_name: "Ad Agency Studio"
  request_size_limit_bytes: 157286400
  logs_retention_sec: 604800
}}
auth {{
  auth_token_ttl_sec: 3600
  refresh_token_ttl_sec: 2592000
}}
jobs {{}}
record_apis: [
{apis}
]
"""
    out = pathlib.Path(__file__).resolve().parent.parent / "traildepot" / "config.textproto"
    out.write_text(config)
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
