# frozen_string_literal: true

require "logger"

module Langfuse
  # Configuration object for Langfuse client
  #
  # @example Global configuration
  #   Langfuse.configure do |config|
  #     config.public_key = ENV['LANGFUSE_PUBLIC_KEY']
  #     config.secret_key = ENV['LANGFUSE_SECRET_KEY']
  #     config.cache_ttl = 120
  #   end
  #
  # @example Per-client configuration
  #   config = Langfuse::Config.new do |c|
  #     c.public_key = "pk_..."
  #     c.secret_key = "sk_..."
  #   end
  #
  # rubocop:disable Metrics/ClassLength
  class Config
    # @return [String, nil] Langfuse public API key
    attr_accessor :public_key

    # @return [String, nil] Langfuse secret API key
    attr_accessor :secret_key

    # @return [String] Base URL for Langfuse API
    attr_accessor :base_url

    # @return [Integer] HTTP request timeout in seconds
    attr_accessor :timeout

    # @return [Logger] Logger instance for debugging
    attr_accessor :logger

    # @return [Integer] Cache TTL in seconds
    attr_accessor :cache_ttl

    # @return [Integer] Maximum number of cached items
    attr_accessor :cache_max_size

    # @return [Symbol] Cache backend (:memory, :rails, or :auto)
    attr_accessor :cache_backend

    # @return [Integer] Lock timeout in seconds for distributed cache stampede protection
    attr_accessor :cache_lock_timeout

    # @return [Boolean] Enable stale-while-revalidate caching (requires cache_stale_ttl > 0 to activate)
    attr_accessor :cache_stale_while_revalidate

    # @return [Integer, Symbol] Stale TTL in seconds (grace period for serving stale data, default: 0)
    #   Accepts :indefinite which is automatically normalized to 1000 years (31,536,000,000 seconds) for practical "never expire" behavior.
    attr_accessor :cache_stale_ttl

    # @return [Integer] Number of background threads for cache refresh
    attr_accessor :cache_refresh_threads

    # @return [#call, nil] Observer called for prompt cache events
    attr_accessor :prompt_cache_observer

    # @return [Boolean] Use OpenTelemetry batch scheduling for trace export
    attr_accessor :tracing_async

    # @return [Integer] Number of events to batch before sending
    attr_accessor :batch_size

    # @return [Integer] Interval in seconds to flush buffered events
    attr_accessor :flush_interval

    # @return [Symbol] Reserved no-op queue name for future async job integration
    attr_accessor :job_queue

    # @return [String, nil] Default tracing environment applied to new traces/observations
    attr_accessor :environment

    # @return [String, nil] Default release identifier applied to new traces/observations
    attr_accessor :release

    # @return [Float] Trace sampling rate from 0.0 to 1.0
    attr_reader :sample_rate

    # @return [#call, nil] Callback that decides whether an ended span should export to Langfuse.
    attr_accessor :should_export_span

    # @return [#call, nil] Mask callable applied to input, output, and metadata before serialization.
    #   Receives `data:` keyword argument. nil disables masking.
    attr_accessor :mask

    # @return [String] Default Langfuse API base URL
    DEFAULT_BASE_URL = "https://cloud.langfuse.com"

    # @return [Integer] Default HTTP request timeout in seconds
    DEFAULT_TIMEOUT = 5

    # @return [Integer] Default cache TTL in seconds
    DEFAULT_CACHE_TTL = 60

    # @return [Integer] Default maximum number of cached items
    DEFAULT_CACHE_MAX_SIZE = 1000

    # @return [Symbol] Default cache backend
    DEFAULT_CACHE_BACKEND = :memory

    # @return [Integer] Default lock timeout in seconds for cache stampede protection
    DEFAULT_CACHE_LOCK_TIMEOUT = 10

    # @return [Boolean] Default stale-while-revalidate setting
    DEFAULT_CACHE_STALE_WHILE_REVALIDATE = false

    # @return [Integer] Default number of background threads for cache refresh
    DEFAULT_CACHE_REFRESH_THREADS = 5

    # @return [Boolean] Default async processing setting
    DEFAULT_TRACING_ASYNC = true

    # @return [Integer] Default number of events to batch before sending
    DEFAULT_BATCH_SIZE = 50

    # @return [Integer] Default flush interval in seconds
    DEFAULT_FLUSH_INTERVAL = 10

    # @return [Symbol] Default ActiveJob queue name
    DEFAULT_JOB_QUEUE = :default

    # @return [Float] Default trace sampling rate (sample all traces)
    DEFAULT_SAMPLE_RATE = 1.0

    # @return [Integer] Number of seconds representing indefinite cache duration (~1000 years)
    INDEFINITE_SECONDS = 1000 * 365 * 24 * 60 * 60

    # @return [Array<String>] Common CI environment variables that contain a release SHA
    COMMON_RELEASE_ENV_KEYS = %w[
      RENDER_GIT_COMMIT
      CI_COMMIT_SHA
      CIRCLE_SHA1
      SOURCE_VERSION
      TRAVIS_COMMIT
      GIT_COMMIT
      GITHUB_SHA
      BITBUCKET_COMMIT
      BUILD_SOURCEVERSION
      DRONE_COMMIT_SHA
    ].freeze

    # Initialize a new Config object
    #
    # @yield [config] Optional block for configuration
    # @yieldparam config [Config] The config instance
    # @return [Config] a new Config instance
    def initialize
      @public_key = ENV.fetch("LANGFUSE_PUBLIC_KEY", nil)
      @secret_key = ENV.fetch("LANGFUSE_SECRET_KEY", nil)
      @base_url = ENV.fetch("LANGFUSE_BASE_URL", DEFAULT_BASE_URL)
      @timeout = DEFAULT_TIMEOUT
      @cache_ttl = DEFAULT_CACHE_TTL
      @cache_max_size = DEFAULT_CACHE_MAX_SIZE
      @cache_backend = DEFAULT_CACHE_BACKEND
      @cache_lock_timeout = DEFAULT_CACHE_LOCK_TIMEOUT
      @cache_stale_while_revalidate = DEFAULT_CACHE_STALE_WHILE_REVALIDATE
      @cache_stale_ttl = 0 # Default to 0 (SWR disabled, entries expire immediately after TTL)
      @cache_refresh_threads = DEFAULT_CACHE_REFRESH_THREADS
      @prompt_cache_observer = nil
      @tracing_async = DEFAULT_TRACING_ASYNC
      @batch_size = DEFAULT_BATCH_SIZE
      @flush_interval = DEFAULT_FLUSH_INTERVAL
      @job_queue = DEFAULT_JOB_QUEUE
      initialize_tracing_defaults
      @logger = default_logger

      yield(self) if block_given?
    end

    # Validate the configuration
    #
    # @raise [ConfigurationError] if configuration is invalid
    # @return [void]
    def validate!
      validate_connection_settings!
      validate_positive_number!("timeout", timeout)
      validate_non_negative_number!("cache_ttl", cache_ttl)
      validate_positive_number!("cache_max_size", cache_max_size)
      validate_positive_number!("cache_lock_timeout", cache_lock_timeout)
      validate_swr_config!
      validate_cache_backend!
      validate_prompt_cache_observer!
      validate_sample_rate!
      validate_should_export_span!
      validate_mask!
    end

    # Check whether the configuration is valid without raising.
    #
    # @return [Boolean] +true+ if valid, +false+ otherwise
    def valid?
      validate!

      true
    rescue Langfuse::ConfigurationError
      false
    end

    # Validate only the settings tracing setup and export consume.
    #
    # Deliberately narrower than {#validate!}: invalid cache/client settings
    # must never disable tracing (parity with the Python and JS SDKs), and
    # tracing-only settings like batch_size never fail client validation.
    #
    # @api private
    # @raise [ConfigurationError] with a message naming the offending tracing setting
    # @return [void]
    def validate_tracing!
      validate_connection_settings!
      validate_should_export_span!
      validate_batch_size!
      validate_flush_interval!
    end

    # Normalize stale_ttl value
    #
    # Converts :indefinite to 1000 years in seconds for practical "never expire"
    # behavior while keeping the value finite for calculations.
    #
    # @return [Integer] Normalized stale TTL in seconds
    #
    # @example
    #   config.cache_stale_ttl = 300
    #   config.normalized_stale_ttl # => 300
    #
    #   config.cache_stale_ttl = :indefinite
    #   config.normalized_stale_ttl # => 31536000000
    def normalized_stale_ttl
      cache_stale_ttl == :indefinite ? INDEFINITE_SECONDS : cache_stale_ttl
    end

    # Set trace sampling rate.
    #
    # @param value [Numeric, String] Sampling rate from 0.0 to 1.0
    # @raise [ConfigurationError] if value is non-numeric or outside 0.0..1.0
    # @return [Float]
    def sample_rate=(value)
      @sample_rate = coerce_sample_rate(value)
    end

    private

    def default_logger
      if defined?(Rails) && Rails.respond_to?(:logger)
        Rails.logger
      else
        Logger.new($stdout, level: Logger::WARN)
      end
    end

    def initialize_tracing_defaults
      @environment = env_value("LANGFUSE_TRACING_ENVIRONMENT")
      @release = env_value("LANGFUSE_RELEASE") || detect_release_from_ci_env
      self.sample_rate = env_value("LANGFUSE_SAMPLE_RATE") || DEFAULT_SAMPLE_RATE
      @should_export_span = nil
      @mask = nil
    end

    # The keys and URL identifying the Langfuse backend — required by both
    # client validation and tracing readiness.
    def validate_connection_settings!
      validate_required_string!("public_key", public_key)
      validate_required_string!("secret_key", secret_key)
      validate_required_string!("base_url", base_url, message: "base_url cannot be empty")
    end

    # Type checks precede comparisons so bad types raise ConfigurationError
    # instead of leaking ArgumentError/NoMethodError through #valid?.
    def validate_required_string!(name, value, message: "#{name} is required")
      return if value.is_a?(String) && !value.empty?

      raise ConfigurationError, message
    end

    def validate_positive_number!(name, value)
      return if value.is_a?(Numeric) && value.positive?

      raise ConfigurationError, "#{name} must be positive"
    end

    def validate_non_negative_number!(name, value)
      return if value.is_a?(Numeric) && !value.negative?

      raise ConfigurationError, "#{name} must be non-negative"
    end

    # SpanProcessor computes batch_size * 2 and flush_interval * 1000, so both
    # must be type-checked before tracing setup to avoid crashes mid-export.
    def validate_batch_size!
      return if batch_size.is_a?(Integer) && batch_size.positive?

      raise ConfigurationError, "batch_size must be a positive Integer"
    end

    def validate_flush_interval!
      return if flush_interval.is_a?(Numeric) && flush_interval.positive?

      raise ConfigurationError, "flush_interval must be a positive number"
    end

    def validate_cache_backend!
      valid_backends = %i[memory rails auto]
      return if valid_backends.include?(cache_backend)

      raise ConfigurationError,
            "cache_backend must be one of #{valid_backends.inspect}, got #{cache_backend.inspect}"
    end

    def validate_prompt_cache_observer!
      return if prompt_cache_observer.nil? || prompt_cache_observer.respond_to?(:call)

      raise ConfigurationError, "prompt_cache_observer must respond to #call"
    end

    def validate_swr_config!
      validate_swr_stale_ttl!
      validate_refresh_threads!
    end

    def validate_swr_stale_ttl!
      # Check if SWR is enabled but stale_ttl is nil
      if cache_stale_while_revalidate && cache_stale_ttl.nil?
        raise ConfigurationError,
              "cache_stale_ttl cannot be nil when cache_stale_while_revalidate is enabled. " \
              "Set it to cache_ttl for a logical default, or use :indefinite for never-expiring cache."
      end

      # Validate that cache_stale_ttl is not nil (unless already caught by SWR check)
      if cache_stale_ttl.nil?
        raise ConfigurationError,
              "cache_stale_ttl must be non-negative or :indefinite"
      end

      # Accept :indefinite or any non-negative numeric value; reject everything else
      return if cache_stale_ttl == :indefinite
      return if cache_stale_ttl.is_a?(Numeric) && !cache_stale_ttl.negative?

      raise ConfigurationError,
            "cache_stale_ttl must be non-negative or :indefinite"
    end

    def validate_refresh_threads!
      validate_positive_number!("cache_refresh_threads", cache_refresh_threads)
    end

    def validate_sample_rate!
      return if sample_rate.is_a?(Numeric) && sample_rate.between?(0.0, 1.0)

      raise ConfigurationError, "sample_rate must be between 0.0 and 1.0"
    end

    def validate_mask!
      return if mask.nil? || mask.respond_to?(:call)

      raise ConfigurationError, "mask must respond to #call"
    end

    def validate_should_export_span!
      return if should_export_span.nil? || should_export_span.respond_to?(:call)

      raise ConfigurationError, "should_export_span must respond to #call"
    end

    def detect_release_from_ci_env
      COMMON_RELEASE_ENV_KEYS.each do |key|
        value = env_value(key)
        return value if value
      end

      nil
    end

    def env_value(key)
      value = ENV.fetch(key, nil)
      return nil if value.nil? || value.empty?

      value
    end

    def coerce_sample_rate(value)
      numeric_value = if value.is_a?(Numeric)
                        value.to_f
                      elsif value.is_a?(String)
                        Float(value)
                      else
                        raise ConfigurationError, "sample_rate must be numeric"
                      end

      return numeric_value if numeric_value.between?(0.0, 1.0)

      raise ConfigurationError, "sample_rate must be between 0.0 and 1.0"
    rescue ArgumentError, TypeError
      raise ConfigurationError, "sample_rate must be numeric"
    end
  end
  # rubocop:enable Metrics/ClassLength
end
