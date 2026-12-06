# frozen_string_literal: true

# Cap libvips worker pool and operation cache to keep native memory bounded on
# small hosts (1 GB RAM). Override via VIPS_CONCURRENCY / VIPS_CACHE_MAX* envs.
if defined?(Vips)
  Vips.concurrency_set(ENV.fetch("VIPS_CONCURRENCY", 1).to_i)
  Vips.cache_set_max(ENV.fetch("VIPS_CACHE_MAX", 0).to_i)
  Vips.cache_set_max_mem(ENV.fetch("VIPS_CACHE_MAX_MEM", 0).to_i)
  Vips.cache_set_max_files(ENV.fetch("VIPS_CACHE_MAX_FILES", 0).to_i)
end
