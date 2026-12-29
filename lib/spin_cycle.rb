# frozen_string_literal: true
# strict: true

# SpinCycle: one job per interval, whatever restarts or races.
#
#   require "spin_cycle/jobs"
#   cycle = SpinCycle::Scheduler.new(SpinCycle::Jobs.new(db, queue))
#   cycle.register("prune-cache", every_ms: 900_000, handler: "prune_cache")
#   cycle.tick     # call it often, from any number of processes
#
# Slots are anchor_ms + n * every_ms in UTC epoch milliseconds. A store keeps each
# schedule's next slot, and moves it in the same atomic step that enqueues the job, so a
# slot is enqueued at most once and no process has to lead. After downtime only the latest
# missed slot is enqueued. The job still runs at least once: handlers must be idempotent.
require_relative "spin_cycle/version"

module SpinCycle
  @init_count = (@init_count || 0) + 1

  def self.init_count = @init_count

  class Error < StandardError; end

  # Raised by a store that is locked for now. tick reports it as :busy.
  class Busy < Error; end

  # One registered schedule.
  class Schedule
    attr_reader :id, :every_ms, :anchor_ms, :handler, :payload

    def initialize(id, every_ms, anchor_ms, handler, payload)
      @id = id
      @every_ms = every_ms
      @anchor_ms = anchor_ms
      @handler = handler
      @payload = payload
    end

    # The latest slot at or before now, and the first one at or after it.
    def latest(now) = now - ((now - @anchor_ms) % @every_ms)
    def upcoming(now) = latest(now + @every_ms - 1)

    # The key of the slot's job.
    def key(slot) = "spin-cycle:#{@id}:#{slot}"
  end

  # Enqueues what is due on a store: SpinCycle::Jobs, SpinCycle::Kick, or any object with its methods.
  class Scheduler
    def initialize(store)
      @store = store
      @schedules = []
    end

    # Adds a schedule; its first slot is the first at or after now. The id names it for good:
    # another interval or anchor under a known id is refused, so give a changed one a new id.
    # The handler and payload may change.
    def register(id, every_ms:, handler:, anchor_ms: 0, payload: "")
      raise ArgumentError, "every_ms must be at least 1" if every_ms < 1
      raise ArgumentError, "schedule #{id} is already registered" if @schedules.any? { |known| known.id == id }

      schedule = Schedule.new(id, every_ms, anchor_ms, handler, payload)
      raise Error, "schedule #{id} is stored with another interval or anchor" unless @store.add(schedule, schedule.upcoming(@store.now_ms))

      @schedules << schedule
      self
    end

    # Enqueues what is due. Returns each schedule's outcome by id:
    #   :idle          nothing due
    #   :enqueued      its latest due slot was enqueued
    #   :duplicate     a job with that slot's key was there already; the slot counts as done
    #   :lost          another process took the slot
    #   :busy          the store was locked; the next tick tries again
    #   :clock_behind  the next slot is over an interval away: the clock was set back, or was
    #                  ahead when it last ran. Nothing runs until then, or until rewind.
    def tick
      outcomes = {}
      @schedules.each do |schedule|
        outcomes[schedule.id] = begin
          advance(schedule, @store.next_at(schedule.id), @store.now_ms)
        rescue Busy
          :busy
        end
      end
      outcomes
    end

    # The next slot of a registered schedule.
    def next_at(id) = @store.next_at(id)

    # An operator's answer to :clock_behind: the next slot is again the first at or after now.
    # A slot whose job is still in the queue is not enqueued twice; one already pruned can be.
    # False when no such schedule is registered here.
    def rewind(id)
      schedule = @schedules.find { |known| known.id == id }
      return false if schedule.nil?

      @store.move(id, schedule.upcoming(@store.now_ms))
      true
    end

    private

    # seen is the next slot as it was read: a store refuses to move from any other.
    def advance(schedule, seen, now)
      return @store.take(schedule, seen, schedule.latest(now)) if now >= seen

      seen - now > schedule.every_ms ? :clock_behind : :idle
    end
  end
end
