# SpinCycle

Recurring jobs for [SpinJobs](https://github.com/rubyspins/spin-jobs) and
[SpinKick](https://github.com/rubyspins/spin-kick), on CRuby and in native
[Spinel](https://github.com/matz/spinel) binaries. One job per interval, whatever restarts or races.

```ruby
# Gemfile: gem "spin-cycle" and gem "spin-jobs"
require "spin_cycle/jobs"

SpinCycle::Jobs.install(db)              # idempotent: from a migration or at boot
queue = SpinJobs::Queue.new(db)          # on the same connection
cycle = SpinCycle::Scheduler.new(SpinCycle::Jobs.new(db, queue))
cycle.register("prune-cache", every_ms: 900_000, handler: "prune_cache")

cycle.tick                               # enqueues what is due
```

With SpinKick, the schedules are in the queue's Redis and there is nothing to install:

```ruby
require "spin_cycle/kick"                # with gem "spin-kick"

cycle = SpinCycle::Scheduler.new(SpinCycle::Kick.new(SpinKick::Queue.new(redis)))
```

Call `tick` often, from a worker's loop or a timer, in any number of processes.
[`examples/worker.rb`](examples/worker.rb) schedules and works in one process.

Slots are `anchor_ms + n * every_ms` in UTC epoch milliseconds; `anchor_ms` is 0 by default.
`register` also takes a `payload:`. The job's key names its slot.

## Guarantees

- **A slot is enqueued at most once.** The next slot is stored, and moves in the transaction
  (in Redis, the Lua script) that enqueues the job. No process has to lead, and a crash leaves neither or both.
- **Pruning finished jobs changes nothing.** The next slot isn't read from them.
- **Downtime is made up with one job**, for the latest missed slot.
- **The job runs at least once**, as every job of both queues. Make its handler idempotent.

`tick` returns each schedule's outcome: `:idle`, `:enqueued`, `:duplicate`, `:lost` (another process
took the slot), `:busy` (the SQLite database was locked) or `:clock_behind`.

`:clock_behind` means that the next slot is more than an interval away, because the clock was set
back or was wrong before. The schedule waits until then. `cycle.rewind(id)` makes it go on from now;
a slot whose job was already pruned (in Redis, whose key's dedupe window ended) can then run again.

`tick` raises `SpinCycle::Error` when a schedule is no longer stored, as when Redis lost its data, and
SpinKick's `ConnectionError` when Redis can't be reached. Ticking again after that is safe.

## Limits

- A schedule's interval and anchor are fixed. To change them, use a new id.
- If the workers stop while a scheduler runs, one job per slot waits for them.
- Native builds need the Spinel that Road pins, as SpinJobs does.
- Needs a SpinKick with `Queue#enqueue_if`, which 0.1.2 doesn't have.
- Tested on SQLite, PostgreSQL 16 and Redis 8. PostgreSQL needs spin-off 0.12 or later.
- No cron expressions, time zones or dashboard.

## Verify

```sh
# spin and spinel on PATH: the Spinel that Road pins, as spin-jobs needs
bin/verify       # the gem and its slot rules
bin/strict
bin/check_stores # SQLite, PostgreSQL and Redis (pg_config and redis-server on PATH), CRuby and native
bin/lint
```

## License

MIT
