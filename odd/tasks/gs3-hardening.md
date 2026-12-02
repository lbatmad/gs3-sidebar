# Spec: hardening and architectural improvements for gs3-sidebar

## Specs
- S1: Eliminate Spotify bearer tokens from process argument vectors (`argv`) by passing headers securely or migrating curl execution to protect local multi-user process inspection.
- S2: Enforce strict `0700` permissions on container directories for Unix domain sockets (`/tmp` and `~/.config/gs3/`) prior to socket creation.
- S3: Decouple external I/O polling and make the doctor validation script resilient to line-number shifts.

## Tasks
- T1 S1 implement secure header passing for Spotify curl calls
- T2 S2 enforce strict 0700 directory permissions for IPC sockets
- T3 S3 refactor doctor script to use structural pattern matching instead of exact line numbers

## Log
- L1: User requested to make a plan with ODD and start implementation of the identified security and architectural improvements.
