# SpinCycle::Kick on Redis, the same on CRuby and as a native binary (bin/check_stores compares
# both with kick.expected). Arguments: a Redis URL and a namespace that nothing else uses.
require "spin_cycle/kick"

URL = ARGV.fetch(0)
SPACE = ARGV.fetch(1)
EVERY = 900_000
START = 1_800_000_000_000 # a slot: a multiple of EVERY
ROUNDS = 60

# One scheduler process: its connection, its clock and the "prune" schedule.
class Scene
  attr_reader :redis, :clock, :queue, :store, :cycle

  def initialize(name, now = START, dedupe_ttl_ms: 86_400_000)
    @redis = SpinKick.connect(URL)
    @clock = SpinKick::ManualClock.new(now)
    @queue = SpinKick::Queue.new(@redis, @clock, namespace: "#{SPACE}:#{name}", dedupe_ttl_ms:)
    @store = SpinCycle::Kick.new(@queue)
    @cycle = SpinCycle::Scheduler.new(@store).register("prune", every_ms: EVERY, handler: "prune")
  end

  # Moves the clock, then ticks.
  def after(delay_ms)
    @clock.advance(delay_ms)
    tick
  end

  def tick = @cycle.tick["prune"].to_s
  def waiting = @queue.counts["pending"]
  def close = @redis.close

  # The stored next slot, as intervals after START.
  def next_slot = (@cycle.next_at("prune") - START) / EVERY
end

def register(cycle, every_ms)
  cycle.register("prune", every_ms:, handler: "prune")
  "accepted"
rescue SpinCycle::Error => e
  e.message
end

def stored_definition
  scene = Scene.new("definition", START - 1)
  puts "early, on time, again: #{scene.tick},#{scene.after(1)},#{scene.tick}"
  job = scene.queue.claim(1000)
  puts "its job: #{job.key} #{job.handler}"
  puts "same schedule in another process: #{register(SpinCycle::Scheduler.new(scene.store), EVERY)}"
  puts "another interval: #{register(SpinCycle::Scheduler.new(scene.store), EVERY * 2)}"
  scene.close
end

def restart_and_downtime
  scene = Scene.new("restart")
  puts "first tick: #{scene.tick}"
  scene.queue.finish(scene.queue.claim(1000))
  scene.close
  scene = Scene.new("restart", START + 1000)
  puts "after a restart: #{scene.tick} waiting=#{scene.waiting}"
  puts "after 1000 slots: #{scene.after(EVERY * 1000)},#{scene.tick} waiting=#{scene.waiting} next=#{scene.next_slot}"
  scene.close
end

# A process reads the next slot, stalls until the job's key may be used again, and wakes up.
def stalled_process
  old = Scene.new("stalled", dedupe_ttl_ms: 1)
  new = Scene.new("stalled", dedupe_ttl_ms: 1)
  schedule = SpinCycle::Schedule.new("prune", EVERY, 0, "prune", "")
  seen = old.cycle.next_at("prune")
  outcome = new.tick
  sleep 0.05
  puts "another process: #{outcome}, the stalled one: #{old.store.take(schedule, seen, START)} waiting=#{old.waiting}"
  old.close
  new.close
end

def clock_and_rewind
  scene = Scene.new("clock")
  scene.after(EVERY * 100_000)
  puts "a jump, corrected: #{scene.after(-EVERY * 100_000)}"
  puts "rewound: #{scene.cycle.rewind("prune")} #{scene.tick}"
  scene.cycle.rewind("prune")
  puts "rewound to a slot already enqueued: #{scene.tick} waiting=#{scene.waiting}"
  scene.close
end

def lost_data
  scene = Scene.new("lost")
  scene.redis.call("DEL", "#{SPACE}:lost:cycle:prune:next")
  message = begin
    scene.tick
  rescue SpinCycle::Error => e
    e.message
  end
  puts "Redis lost its data: #{message}"
  scene.close
end

# Ticks once per round, when told to, and answers e for enqueued or - for anything else.
def race(start, done)
  scene = Scene.new("race")
  ROUNDS.times do
    start.read(1)
    done.write(scene.tick == "enqueued" ? "e" : "-")
    done.flush
    scene.clock.advance(EVERY)
  end
  scene.close
  exit!(0)
end

# How many rounds had exactly one winner. Both processes are told to start each round at once.
def single_winners(starts, done)
  wins = 0
  ROUNDS.times do
    starts.each do |start|
      start.write("g")
      start.flush
    end
    wins += 1 if done.read(2).to_s.count("e") == 1
  end
  wins
end

def two_processes
  first, first_start = IO.pipe
  second, second_start = IO.pipe
  done, answer = IO.pipe
  pids = [fork { race(first, answer) }, fork { race(second, answer) }]
  answer.close # so that processes that die end the read
  puts "two processes, one winner per slot: #{single_winners([first_start, second_start], done)}/#{ROUNDS}"
  pids.each { |pid| Process.wait(pid) }
  scene = Scene.new("race")
  puts "one job per slot: #{scene.waiting == ROUNDS} next=#{scene.next_slot}"
  scene.close
end

stored_definition
restart_and_downtime
stalled_process
clock_and_rewind
lost_data
two_processes
