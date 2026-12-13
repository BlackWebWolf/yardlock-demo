# Local webhook receiver

A dependency-free Node program (`receiver.mjs`) that plays the role of a webhook endpoint for Yardlock's `webhook`
notification sink (see [notifications](https://github.com/BlackWebWolf/yardlock/blob/main/docs/notifications.md)).
It verifies the HMAC signature and replay window, deduplicates on the event id, and keeps the events for
`GET /events`. Scenario 16 uses it. No third-party service is involved.

```sh
scripts/receiver/receiver.sh start      # :9477, events in .state/receiver/events.ndjson
scripts/receiver/receiver.sh stop
```

Point the Yardlock gateway and jobs worker at it with `sinks.json.example` (the sinks file is server
configuration: `YARDLOCK_NOTIFY_SINKS_FILE`, see docs/yardlock-prerequisites.md for the local-stack wiring).
