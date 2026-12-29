source "https://rubygems.org"

gemspec

# The queues, for integration/ and bin/strict
group :test do
  gem "pg", "~> 1.5"
  gem "spin-jobs", "~> 0.4.0"
  gem "spin-kick", "~> 0.2.0"
  gem "spin-off", "~> 0.14"
  gem "sqlite3", "~> 2.0"
end

# bin/lint and bin/strict
group :lint do
  gem "spin-lint", "~> 0.3", require: false
end
