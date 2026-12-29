# The slot rules on a store in memory: the same on CRuby and as a native binary, against
# spin_cycle_test.expected. The stores have their own tests.
require "spin_cycle"

EVERY = 900_000
START = 1_800_000_000_000 # a slot: a multiple of EVERY

class MemoryStore
  attr_accessor :now_ms, :locked
  attr_reader :keys

  def initialize(now_ms)
    @now_ms = now_ms
    @locked = false
    @next_at = {}
    @timing = {}
    @keys = []
  end

  def add(schedule, first)
    timing = "#{schedule.every_ms}/#{schedule.anchor_ms}"
    @next_at[schedule.id] = first unless @next_at.key?(schedule.id)
    @timing[schedule.id] = timing unless @timing.key?(schedule.id)
    @timing[schedule.id] == timing
  end

  def next_at(id) = @next_at.fetch(id)

  def take(schedule, seen, slot)
    raise SpinCycle::Busy, "locked" if @locked
    return :lost unless @next_at[schedule.id] == seen

    @next_at[schedule.id] = slot + schedule.every_ms
    return :duplicate if @keys.include?(schedule.key(slot))

    @keys << schedule.key(slot)
    :enqueued
  end

  def move(id, slot)
    @next_at[id] = slot
    nil
  end
end

def scheduler(store) = SpinCycle::Scheduler.new(store).register("prune", every_ms: EVERY, handler: "prune")

# The outcome of a tick after each delay.
def ticks(store, scheduler, delays)
  delays.map do |delay|
    store.now_ms += delay
    scheduler.tick["prune"].to_s
  end.join(",")
end

# The slots enqueued so far, as intervals after START.
def slots(store) = store.keys.map { |key| (key.split(":")[2].to_i - START) / EVERY }.join(",")

def refusal
  yield
  "accepted"
rescue ArgumentError, SpinCycle::Error => e
  "#{e.class}: #{e.message}"
end

puts "version=#{SpinCycle::VERSION}"
puts "init_count=#{SpinCycle.init_count}"

store = MemoryStore.new(START - 1)
cycle = scheduler(store)
puts "early, on time, again: #{ticks(store, cycle, [0, 1, 0])}"
puts "a late tick does not shift the slot after it: #{ticks(store, cycle, [EVERY + 1234, EVERY - 1235, 1])}"
puts "after 1000 slots of downtime: #{ticks(store, cycle, [EVERY * 1000, 0])}"
puts "slots: #{slots(store)}"
puts "key: #{store.keys.first}"

store = MemoryStore.new(START)
cycle = scheduler(store)
puts "a small step back, then on: #{ticks(store, cycle, [0, -10, 10, EVERY])}"
puts "a jump, corrected: #{ticks(store, cycle, [EVERY * 100_000, -EVERY * 100_000, EVERY])}"
puts "rewound: #{cycle.rewind("prune")} #{ticks(store, cycle, [0, 0])}"
puts "rewound to a slot already enqueued: #{cycle.rewind("prune")} #{ticks(store, cycle, [0])}"
puts "slots: #{slots(store)}"
puts "rewind of an unknown id: #{cycle.rewind("other")}"

store = MemoryStore.new(START)
cycle = scheduler(store)
store.locked = true
busy = ticks(store, cycle, [0])
store.locked = false
puts "locked, then not: #{busy},#{ticks(store, cycle, [0])}"

store = MemoryStore.new(START + 1)
cycle = SpinCycle::Scheduler.new(store)
cycle.register("past", every_ms: EVERY, anchor_ms: 60_000, handler: "h")
cycle.register("future", every_ms: EVERY, anchor_ms: START + (EVERY * 10) + 5, handler: "h")
puts "first slots follow the anchor: #{cycle.next_at("past") - START},#{cycle.next_at("future") - START}"
puts "twice: #{refusal { cycle.register("past", every_ms: EVERY, anchor_ms: 60_000, handler: "h") }}"
puts "no interval: #{refusal { cycle.register("zero", every_ms: 0, handler: "h") }}"
other = SpinCycle::Scheduler.new(store)
puts "another interval: #{refusal { other.register("past", every_ms: EVERY * 2, anchor_ms: 60_000, handler: "h") }}"
puts "another handler: #{refusal { other.register("past", every_ms: EVERY, anchor_ms: 60_000, handler: "new") }}"
