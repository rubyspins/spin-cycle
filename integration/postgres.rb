# SpinCycle::Jobs on PostgreSQL, the same on CRuby and as a native binary (bin/check_stores compares
# both with postgres.expected). It drops and creates its own tables in the database at ARGV[0].
# SQLite has one writer at a time; here two processes really move the same row at once.
require "spinoff/postgres"
require "spin_cycle/jobs"

URL = ARGV.fetch(0)
EVERY = 900_000
START = 1_800_000_000_000 # a slot: a multiple of EVERY
ROUNDS = 100

# One scheduler process: its connection, its clock and the "prune" schedule.
class Scene
  attr_reader :db, :clock, :store, :cycle

  def self.reset
    db = Spinoff.postgres(URL)
    db.run("DROP TABLE IF EXISTS spin_jobs, spin_jobs_schema, spin_cycle_schedules")
    SpinJobs.install(db)
    SpinCycle::Jobs.install(db)
    db.close
  end

  def initialize
    @db = Spinoff.postgres(URL)
    @clock = SpinJobs::ManualClock.new(START)
    @store = open_store
    @cycle = SpinCycle::Scheduler.new(@store).register("prune", every_ms: EVERY, handler: "prune")
  end

  def open_store = SpinCycle::Jobs.new(@db, SpinJobs::Queue.new(@db, @clock))
  def tick = @cycle.tick["prune"].to_s
  def jobs = @db.single_value("SELECT count(*) FROM spin_jobs", []).to_i
  def close = @db.close

  # The stored next slot, as intervals after START.
  def next_slot = (@cycle.next_at("prune") - START) / EVERY
end

# Exits once its job is inserted, before the transaction commits.
class CrashingJobs < SpinCycle::Jobs
  private

  def enqueue(schedule, slot)
    super
    exit!(9)
  end
end

class CrashingScene < Scene
  def open_store = CrashingJobs.new(@db, SpinJobs::Queue.new(@db, @clock))
end

def crash_before_commit
  Scene.reset
  pid = fork do
    CrashingScene.new.tick
    exit!(0)
  end
  _, status = Process.wait2(pid)
  scene = Scene.new
  puts "crashed: exit=#{status.exitstatus} jobs=#{scene.jobs} next=#{scene.next_slot}"
  puts "the next tick, and again: #{scene.tick},#{scene.tick} jobs=#{scene.jobs}"
  scene.close
end

# Says that it is ready, then when told takes the slot and says what came of it.
def second_taker(ready, start, answer)
  scene = Scene.new
  ready.write("r")
  ready.flush
  start.read(1)
  schedule = SpinCycle::Schedule.new("prune", EVERY, 0, "prune", "")
  answer.write(scene.store.take(schedule, START, START).to_s)
  answer.flush
  exit!(0)
end

# Moves the schedule, tells the second to start and commits once it waits for the row.
def move_under(start)
  db = Spinoff.postgres(URL)
  db.transaction do
    db.write("UPDATE spin_cycle_schedules SET next_at = ? WHERE id = 'prune'", [START + EVERY])
    start.write("g")
    start.flush
    sleep 0.01 while db.single_value("SELECT count(*) FROM pg_locks WHERE NOT granted", []).to_i == 0
  end
  db.close
end

# The first has moved the row and not committed yet: the second waits, then finds it moved.
def overlapping_transactions
  Scene.reset
  ready, ready_w = IO.pipe
  start, start_w = IO.pipe
  answer, answer_w = IO.pipe
  pid = fork { second_taker(ready_w, start, answer_w) }
  answer_w.close # so that a process that dies ends the read
  ready.read(1)
  move_under(start_w)
  puts "the second of two overlapping transactions: #{answer.read}"
  Process.wait(pid)
  scene = Scene.new
  puts "its jobs: #{scene.jobs}"
  scene.close
end

# Ticks once per round, when told to, and answers e for enqueued or - for anything else.
def race(start, done)
  scene = Scene.new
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
  Scene.reset
  first, first_start = IO.pipe
  second, second_start = IO.pipe
  done, answer = IO.pipe
  pids = [fork { race(first, answer) }, fork { race(second, answer) }]
  answer.close # so that processes that die end the read
  puts "two processes, one winner per slot: #{single_winners([first_start, second_start], done)}/#{ROUNDS}"
  pids.each { |pid| Process.wait(pid) }
  scene = Scene.new
  puts "one job per slot: #{scene.jobs == ROUNDS} next=#{scene.next_slot}"
  scene.close
end

def install_when_told(start)
  db = Spinoff.postgres(URL)
  start.read(1)
  SpinCycle::Jobs.install(db)
  db.close
  exit!(0)
end

# Two processes boot at once on a database without the table. How many of them succeed.
def boot_two
  db = Spinoff.postgres(URL)
  db.run("DROP TABLE IF EXISTS spin_cycle_schedules")
  db.close
  start, told = IO.pipe
  pids = Array.new(2) { fork { install_when_told(start) } }
  sleep 0.05 # both connect first
  told.write("gg")
  told.close
  pids.count { |pid| Process.wait2(pid)[1].exitstatus == 0 }
end

def concurrent_installs
  clean = 0
  20.times { clean += boot_two }
  puts "installs at the same time: #{clean}/40"
end

crash_before_commit
overlapping_transactions
two_processes
concurrent_installs
