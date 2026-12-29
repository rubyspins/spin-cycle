require_relative "lib/spin_cycle/version"

Gem::Specification.new do |spec|
  spec.name = "spin-cycle"
  spec.version = SpinCycle::VERSION
  spec.authors = ["SpinCycle contributors"]
  spec.summary = "Recurring jobs for SpinJobs and SpinKick, on CRuby and Spinel"
  spec.description = "Enqueues one job per fixed interval from any number of processes, across " \
                     "restarts, pruning and downtime. Compiles natively with Spinel."
  spec.license = "MIT"
  spec.homepage = "https://github.com/rubyspins/spin-cycle"
  spec.metadata["changelog_uri"] = "https://github.com/rubyspins/spin-cycle/blob/main/CHANGELOG.md"
  spec.metadata["source_code_uri"] = spec.homepage
  spec.required_ruby_version = ">= 3.3"

  # Explicit file list works before the first git commit and ships both require spellings.
  spec.files = [
    "CHANGELOG.md",
    "LICENSE",
    "README.md",
    "spin.toml",
    "spin-cycle.rb",
    "spin_cycle.rb",
    *Dir.glob("spin_cycle/*.rb", base: __dir__).sort,
    *Dir.glob("lib/**/*.rb", base: __dir__).sort,
    *Dir.glob("sig/**/*.rbs", base: __dir__).sort
  ].uniq
  spec.require_paths = ["lib"]
  # rbs -I sig validate checks the signatures in sig/ (bin/verify runs it).
  spec.add_development_dependency "rbs", ">= 3.4", "< 5"
  spec.metadata["rubygems_mfa_required"] = "true"
end
