import Config

# stdout is reserved for the one JSON object a command prints (and the daemon's ready line), so
# every log line goes to stderr.
config :logger,
  level: :warning,
  default_handler: [config: [type: :standard_error]]
