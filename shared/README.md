# Shared

What the client and the server must agree on, kept in one place so both sides follow the same version. The first item is the message format (issue #71).

The client is written in GDScript and the server runs on Node.js, so they cannot import the same code. This folder holds the specs and data files that both sides follow.

If you change a file here, check that the client and the server still match it.

## Message format (#71)

See [Protocol v0](protocol-v0.md) for the proposed JSON messages, field types, sequencing, full snapshots and validation. It is awaiting review; gameplay values and the later binary format are not finalised.
