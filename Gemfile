source "https://rubygems.org"

gemspec

# The store for SpinJobs, in integration/ and bin/strict
group :test do
  gem "spin-jobs", "~> 0.3.4"
  gem "spin-off", "~> 0.14"
  gem "sqlite3", "~> 2.0"
end

# bin/lint and bin/strict
group :lint do
  gem "spin-lint", "~> 0.3", require: false
end
