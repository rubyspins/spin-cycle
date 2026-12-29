# Changelog

## 0.1.0 (unreleased)

- `SpinCycle::Scheduler` enqueues one job per fixed interval, from any number of processes.
- `SpinCycle::Jobs` keeps the schedules of a SpinJobs queue in the same database, SQLite or PostgreSQL.
- `SpinCycle::Kick` keeps the schedules of a SpinKick queue in its Redis.
