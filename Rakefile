# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)

desc "Check bundled examples for Ruby syntax errors"
task :examples do
  Dir[File.join(__dir__, "examples", "*.rb")].sort.each do |path|
    ruby "-c", path
  end
end

task default: %i[spec examples]
