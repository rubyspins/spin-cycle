# SpinCycle::Jobs on SQLite, the same on CRuby and as a native binary (bin/check_stores compares
# both with jobs.expected). A manual clock drives time; processes are ordered with pipes.
# The argument is a prefix for the names of its database files.
require "spin_cycle/jobs"

PREFIX = ARGV.fetch(0)
EVERY = 900_000
START = 1_800_000_000_000 # a slot: a multiple of EVERY
ROUNDS = 60

# Exits once its job is inserted, before the transaction commits.
class CrashingJobs < SpinCycle::Jobs
  private

  def enqueue(schedule, slot)
    super
    exit!(9)
  end
end

# One scheduler process: its connection, its clock and the "prune" schedule.
class Scene
  attr_reader :db, :clock, :queue, :store, :cycle

  # A path with empty tables.
  def self.path(name)
    path = "#{PREFIX}-#{name}.sqlite3"
    db = Spinoff.sqlite(path, journal_mode: "wal")
    db.run("DROP TABLE IF EXISTS spin_jobs; DROP TABLE IF EXISTS spin_jobs_schema; DROP TABLE IF EXISTS spin_cycle_schedules")
    SpinJobs.install(db)
    SpinCycle::Jobs.install(db)
    db.close
    path
  end

  def initialize(path, now = START)
    @db = Spinoff.sqlite(path, journal_mode: "wal", busy_timeout: 2000)
    @clock = SpinJobs::ManualClock.new(now)
    @queue = SpinJobs::Queue.new(@db, @clock)
    @store = open_store
    @cycle = SpinCycle::Scheduler.new(@store).register("prune", every_ms: EVERY, handler: "prune")
  end

  def open_store = SpinCycle::Jobs.new(@db, @queue)

  # Moves the clock, then ticks.
  def after(delay_ms)
    @clock.advance(delay_ms)
    tick
  end

  def tick = @cycle.tick["prune"].to_s
  def jobs = @db[:spin_jobs].count
  def close = @db.close

  # The stored next slot, as intervals after START.
  def next_slot = (@cycle.next_at("prune") - START) / EVERY

  # The slots enqueued so far, as intervals after START.
  def slots
    found = []
    @db.each_values("SELECT key FROM spin_jobs ORDER BY run_at, id", []) do |row|
      found << ((row[0].to_s.split(":")[2].to_i - START) / EVERY)
    end
    found.join(",")
  end
end

class CrashingScene < Scene
  def open_store = CrashingJobs.new(@db, @queue)
end

def stored_definition
  scene = Scene.new(Scene.path("definition"))
  other = SpinCycle::Scheduler.new(scene.store)
  puts "its slot: #{scene.tick} #{scene.queue.claim(1000).key}"
  puts "same schedule in another process: #{register(other, EVERY)}"
  puts "another interval: #{register(SpinCycle::Scheduler.new(scene.store), EVERY * 2)}"
  scene.close
end

def register(cycle, every_ms)
  cycle.register("prune", every_ms:, handler: "prune")
  "accepted"
rescue SpinCycle::Error => e
  e.message
end

# The stored slot, not the jobs table, is the memory: pruning every job changes nothing.
def restart_after_pruning
  path = Scene.path("restart")
  scene = Scene.new(path)
  scene.tick
  scene.queue.finish(scene.queue.claim(1000))
  scene.clock.advance(1000)
  puts "pruned: #{scene.queue.prune_done(0)} left=#{scene.jobs}"
  scene.close
  scene = Scene.new(path, START + 1000)
  puts "after a restart: #{scene.tick} jobs=#{scene.jobs}"
  puts "the next slot: #{scene.after(EVERY - 1000)} #{scene.slots}"
  scene.close
end

# A process reads the next slot, stalls, and wakes up after another has moved on.
def stalled_process
  path = Scene.path("stalled")
  old = Scene.new(path)
  new = Scene.new(path)
  schedule = SpinCycle::Schedule.new("prune", EVERY, 0, "prune", "")
  seen = old.cycle.next_at("prune")
  puts "another process: #{new.tick}, the stalled one: #{old.store.take(schedule, seen, START)}"
  new.after(EVERY * 3)
  puts "slots later: #{old.store.take(schedule, seen, START + EVERY)} next=#{old.next_slot} slots=#{old.slots}"
  old.close
  new.close
end

def crash_before_commit
  path = Scene.path("crash")
  pid = fork do
    CrashingScene.new(path).tick
    exit!(0)
  end
  _, status = Process.wait2(pid)
  scene = Scene.new(path)
  puts "crashed: exit=#{status.exitstatus} jobs=#{scene.jobs} next=#{scene.next_slot}"
  puts "the next tick: #{scene.tick} #{scene.slots}"
  scene.close
end

def busy_database
  path = Scene.path("busy")
  holder = Spinoff.sqlite(path)
  scene = Scene.new(path, START - 1)
  scene.db.run("PRAGMA busy_timeout = 20")
  holder.run("BEGIN IMMEDIATE")
  puts "locked, nothing due, then due: #{scene.tick},#{scene.after(1)}"
  holder.run("COMMIT")
  puts "unlocked: #{scene.tick} #{scene.slots}"
  scene.close
  holder.close
end

# Ticks once per round, when told to, and answers e for enqueued or - for anything else.
def race(path, start, done)
  scene = Scene.new(path)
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

# No connection is open across the forks: SQLite forbids that.
def two_processes
  path = Scene.path("race")
  first, first_start = IO.pipe
  second, second_start = IO.pipe
  done, answer = IO.pipe
  pids = [fork { race(path, first, answer) }, fork { race(path, second, answer) }]
  answer.close # so that processes that die end the read
  puts "two processes, one winner per slot: #{single_winners([first_start, second_start], done)}/#{ROUNDS}"
  pids.each { |pid| Process.wait(pid) }
  scene = Scene.new(path)
  puts "every slot once: #{scene.slots == (0...ROUNDS).to_a.join(",")}"
  scene.close
end

# Idempotent: the slot in the key says whether this one is done.
class Prune
  attr_reader :runs, :pruned

  def initialize
    @runs = 0
    @pruned = []
  end

  def perform(job)
    @runs += 1
    @pruned << job.key unless @pruned.include?(job.key)
  end
end

# Enqueued once is not run once: a worker whose lease expires leaves the job to run again.
def at_least_once
  scene = Scene.new(Scene.path("delivery"))
  scene.tick
  handler = Prune.new
  handler.perform(scene.queue.claim(1000)) # then the worker dies before finish
  scene.clock.advance(1000)
  outcome = SpinJobs::Worker.new(scene.queue, SpinJobs::Registry.new.register("prune", handler)).work_once
  puts "a worker died: jobs=#{scene.jobs} #{outcome} runs=#{handler.runs} effects=#{handler.pruned.length}"
  scene.close
end

stored_definition
restart_after_pruning
stalled_process
crash_before_commit
busy_database
two_processes
at_least_once
