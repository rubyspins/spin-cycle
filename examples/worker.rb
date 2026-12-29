# One process that schedules and works, until SIGTERM or Ctrl-C:
#
#   ruby examples/worker.rb app.sqlite3
#
# Run as many as you like: they take turns by themselves. Nothing here starts on its own in
# a web server.
require "spin_cycle/jobs"

class Tidy
  def perform(job) = puts("tidy #{job.key}")
end

$stdout.sync = true
db = Spinoff.sqlite(ARGV.fetch(0), journal_mode: "wal", busy_timeout: 2000)
SpinJobs.install(db)
SpinCycle::Jobs.install(db)
queue = SpinJobs::Queue.new(db)
cycle = SpinCycle::Scheduler.new(SpinCycle::Jobs.new(db, queue))
cycle.register("tidy", every_ms: 2000, handler: "tidy")
worker = SpinJobs::Worker.new(queue, SpinJobs::Registry.new.register("tidy", Tidy.new))

stopping = false
Signal.trap("TERM") { stopping = true }
Signal.trap("INT") { stopping = true }
until stopping
  cycle.tick.each { |id, outcome| warn "#{id}: #{outcome}" if outcome == :clock_behind }
  worker.drain(10)
  queue.prune_done(86_400_000)
  sleep 0.5
end
db.close
puts "stopped"
