# The plane

The plane is a small service that runs a house's recurring agent work. It keeps its record in PostgreSQL and answers
on loopback only.

## Install and run

```bash
bin/plane/install.sh install     # build a release of HEAD, flip it in, seat and start the unit, prove /health
bin/plane/install.sh status      # the unit, the release it runs, and /health
bin/plane/install.sh measure     # idle memory, release size, database size
```

The database and its role are made once by the machine's owner:

```bash
psql -h localhost -U postgres -c "CREATE ROLE ymir_plane LOGIN CREATEDB"
psql -h localhost -U postgres -c "CREATE DATABASE ymir_plane OWNER ymir_plane"
```

Settings live in `~/.config/ymir-plane/plane.env` (written once, never overwritten): `PLANE_DATABASE_URL`,
`PLANE_PORT` (default 3897), `PLANE_BIND` (default `127.0.0.1`).

## /health

`GET /health` answers `200` with `{"status":"ok","database":"ok",...}`, or `503` with the database's error when it
does not answer. The canary on another machine reads it.
