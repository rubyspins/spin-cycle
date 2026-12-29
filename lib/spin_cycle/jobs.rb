# frozen_string_literal: true
# strict: true

require "spin_jobs"
require_relative "../spin_cycle"

module SpinCycle
  # Keeps the schedules of a SpinJobs queue in a table of the same database. db is the
  # queue's own connection, so the job and the move commit together.
  class Jobs
    # Creates the table when missing: from a migration or at boot. The lock is for PostgreSQL,
    # where two processes can both find it missing and one of them then fails.
    def self.install(db)
      db.transaction(immediate: true) do
        db.advisory_lock("spin_cycle.install")
        db.run(<<~SQL)
          CREATE TABLE IF NOT EXISTS spin_cycle_schedules (
            id TEXT PRIMARY KEY,
            every_ms BIGINT NOT NULL,
            anchor_ms BIGINT NOT NULL,
            next_at BIGINT NOT NULL
          )
        SQL
      end
      nil
    end

    def initialize(db, queue)
      @db = db
      @queue = queue
    end

    def now_ms = @queue.clock.now_ms

    # Stores a new schedule with its first slot. False when the id has another interval or anchor.
    def add(schedule, first)
      @db.write("INSERT INTO spin_cycle_schedules (id, every_ms, anchor_ms, next_at) VALUES (?, ?, ?, ?) ON CONFLICT (id) DO NOTHING",
        [schedule.id, schedule.every_ms, schedule.anchor_ms, first])
      same = @db.single_value("SELECT count(*) FROM spin_cycle_schedules WHERE id = ? AND every_ms = ? AND anchor_ms = ?",
        [schedule.id, schedule.every_ms, schedule.anchor_ms])
      same.to_i == 1 # strict: allow a database value
    end

    # A plain read: an idle tick takes no write lock.
    def next_at(id)
      stored = @db.single_value("SELECT next_at FROM spin_cycle_schedules WHERE id = ?", [id])
      gone = stored.nil? # strict: allow a database value
      raise Error, "schedule #{id} is no longer stored: register it again" if gone

      stored.to_i # strict: allow a database value
    rescue Spinoff::DatabaseBusy
      raise Busy, "the database is locked"
    end

    # Enqueues slot if the next one is still seen. One transaction: a crash or an error
    # leaves neither the job nor the move.
    def take(schedule, seen, slot)
      outcome = :lost
      @db.transaction(immediate: true) do
        moved = @db.write("UPDATE spin_cycle_schedules SET next_at = ? WHERE id = ? AND next_at = ?",
          [slot + schedule.every_ms, schedule.id, seen])
        outcome = enqueue(schedule, slot) ? :enqueued : :duplicate if moved == 1
      end
      outcome
    rescue Spinoff::DatabaseBusy
      raise Busy, "the database is locked"
    end

    def move(id, slot)
      @db.write("UPDATE spin_cycle_schedules SET next_at = ? WHERE id = ?", [slot, id])
      nil
    end

    private

    # False when the slot's job is there already.
    def enqueue(schedule, slot)
      id = @queue.enqueue(schedule.key(slot), schedule.handler, schedule.payload, run_at_ms: slot)
      !id.nil?
    end
  end
end
