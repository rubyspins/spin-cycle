# Changelog

## 0.1.1 (2026-12-31)

- The gem's files have no `# frozen_string_literal: true`: run Ruby with `--enable-frozen-string-literal` to freeze string literals, as Spinel does.

## 0.1.0 (2026-12-29)

- `SpinCycle::Scheduler` enqueues one job per fixed interval, from any number of processes.
- `SpinCycle::Jobs` keeps the schedules of a SpinJobs queue in the same database, SQLite or PostgreSQL.
- `SpinCycle::Kick` keeps the schedules of a SpinKick queue in its Redis.
