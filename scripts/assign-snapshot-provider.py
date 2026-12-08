#!/usr/bin/env python3
"""Assign a provider to an account's unassigned documents in a sandbox copy."""

import argparse
import json
import os
from pathlib import Path
from uuid import uuid4


DOCUMENT_TYPES = {"SupplierInvoice", "SupplierCreditNote"}


def assign_provider(snapshot, account_name, provider_name):
    if snapshot.get("schemaVersion") not in (1, 3):
        raise ValueError("Expected a browser ledger cache snapshot.")

    payload = snapshot["payload"]
    accounts = [
        account for account in payload["accounts"]
        if account["name"] == account_name and not account.get("deletedAt")
    ]
    if len(accounts) != 1:
        raise ValueError("The account name must match exactly one active account.")
    account_id = accounts[0]["id"]
    events = payload["events"]
    if not events:
        raise ValueError("Expected an event history.")

    current = {}
    deleted = set()
    known_providers = {}
    for event in sorted(events, key=lambda event: event["sequence"]):
        data = event["data"]
        kind = event["eventType"]
        if kind == "movement_created":
            movement = data["movement"]
            movement_id = movement["id"]
            current[movement_id] = movement
        elif kind == "movement_updated":
            movement = data
            movement_id = data["movementId"]
            if movement_id in current:
                current[movement_id] = movement
        elif kind == "movement_deleted":
            deleted.add(data["movementId"])
            continue
        else:
            raise ValueError("Snapshot contains an unsupported event type.")

        provider = movement.get("provider")
        if provider and provider["name"].casefold() == provider_name.casefold():
            known_providers[provider["id"]] = provider

    if len(known_providers) > 1:
        raise ValueError("More than one provider already uses that name.")
    provider = next(iter(known_providers.values()), {"id": uuid4().hex, "name": provider_name})
    sequence = max(event["sequence"] for event in events)
    updates = []
    for movement_id, movement in current.items():
        if (
            movement_id not in deleted
            and movement["accountId"] == account_id
            and movement["movementType"] in DOCUMENT_TYPES
            and not movement.get("provider")
        ):
            sequence += 1
            data = {key: value for key, value in movement.items() if key != "id"}
            data.update(movementId=movement_id, description=None, provider=provider)
            updates.append({
                "id": uuid4().hex,
                "eventType": "movement_updated",
                "version": 1,
                "sequence": sequence,
                "data": data,
            })

    if not updates:
        raise ValueError("No unassigned, active invoices or credit notes match that account.")
    return {
        **snapshot,
        "payload": {**payload, "events": [*events, *updates], "lastEventSequence": sequence},
    }, len(updates)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--account", required=True, help="exact name of the account to update")
    parser.add_argument("--provider", required=True)
    args = parser.parse_args()

    try:
        name = args.provider.strip()
        if not name:
            raise ValueError("Provider name cannot be empty.")
        source = json.loads(args.source.read_text(encoding="utf-8"))
        updated, count = assign_provider(source, args.account, name)
        content = json.dumps(updated, ensure_ascii=False, allow_nan=False, indent=2)
        fd = os.open(args.output, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            file.write(content + "\n")
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as error:
        parser.exit(1, f"Could not prepare provider snapshot: {error}\n")

    print(f"Assigned one provider to {count} documents in {args.output}. Source unchanged.")


if __name__ == "__main__":
    main()
