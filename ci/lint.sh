#!/usr/bin/env bash
# Local checks for the CI files (no network, no GitLab/GitHub API): YAML parses, every container image and action is
# pinned by digest/SHA (the YARDLOCK_CI_IMAGE variable is the documented exception: you set it to your build by
# digest), the shell script parses, Dockerfile bases are pinned.
set -euo pipefail
cd "$(dirname "$0")"
ruby -ryaml -e '
bad = 0
walk = lambda do |o, path, &blk|
  case o
  when Hash then o.each { |k, v| blk.call(k, v, path); walk.call(v, path + [k], &blk) }
  when Array then o.each { |v| walk.call(v, path, &blk) }
  end
end
ARGV.each do |f|
  d = YAML.load_file(f); puts "yaml ok: #{f}"
  walk.call(d, []) do |k, v, _|
    img = (k == "image" && v.is_a?(String)) ? v : (k == "image" && v.is_a?(Hash) ? v["name"] : nil)
    img = v if k == "uses" && v.is_a?(String)
    next unless img
    ok = img =~ /@sha256:[0-9a-f]{64}\z/ || img =~ /@[0-9a-f]{40}\z/ || img =~ /YARDLOCK_CI_IMAGE/
    puts "#{ok ? "pinned" : "NOT PINNED"}: #{img}"; bad += 1 unless ok
  end
end
File.readlines("Dockerfile.ci").grep(/^FROM /).each do |l|
  ok = l =~ /@sha256:[0-9a-f]{64}/; puts "#{ok ? "pinned" : "NOT PINNED"}: #{l.strip}"; bad += 1 unless ok
end
exit(bad.zero? ? 0 : 1)
' .gitlab-ci.yml github-actions/yardlock.yml
sh -n scripts/yardlock-ci.sh && echo "sh ok: scripts/yardlock-ci.sh"
