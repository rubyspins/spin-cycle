# frozen_string_literal: true
# strict: true

require "spin_kick"
require_relative "../spin_cycle"

module SpinCycle
  # Keeps the schedules of a SpinKick queue in the same Redis, under the queue's namespace.
  # Queue#enqueue_if moves the next slot and enqueues the job in one Lua script.
  class Kick
    def initialize(queue)
      @queue = queue
      @redis = queue.redis
    end

    def now_ms = @queue.clock.now_ms

    # Stores a new schedule with its first slot. False when the id has another interval or anchor.
    def add(schedule, first)
      timing = "#{schedule.every_ms}/#{schedule.anchor_ms}"
      @redis.call("SET", redis_key(schedule.id, "timing"), timing, "NX")
      return false if @redis.call("GET", redis_key(schedule.id, "timing")).to_s != timing

      @redis.call("SET", redis_key(schedule.id, "next"), first.to_s, "NX")
      true
    end

    def next_at(id)
      stored = @redis.call("GET", redis_key(id, "next")).to_s
      raise Error, "schedule #{id} is no longer stored: register it again" if stored.empty?

      stored.to_i
    end

    # Enqueues slot if the next one is still seen.
    def take(schedule, seen, slot)
      id = @queue.enqueue_if(redis_key(schedule.id, "next"), seen.to_s, (slot + schedule.every_ms).to_s,
        schedule.key(slot), schedule.handler, schedule.payload, run_at_ms: slot)
      return :lost if id == false # strict: allow a Redis reply

      id.nil? ? :duplicate : :enqueued # strict: allow a Redis reply
    end

    def move(id, slot)
      @redis.call("SET", redis_key(id, "next"), slot.to_s)
      nil
    end

    private

    def redis_key(id, name) = "#{@queue.namespace}:cycle:#{id}:#{name}"
  end
end
