--!strict
-- Token-bucket rate limiter keyed by anything (usually a Player).
-- Used on every RemoteEvent handler to stop flooding (sharp edge SE-5).

local RateLimiter = {}
RateLimiter.__index = RateLimiter

type Bucket = { tokens: number, last: number }

export type RateLimiter = typeof(setmetatable(
	{} :: {
		_rate: number,
		_burst: number,
		_buckets: { [any]: Bucket },
	},
	RateLimiter
))

-- rate: tokens refilled per second. burst: bucket capacity.
function RateLimiter.new(rate: number, burst: number?): RateLimiter
	return setmetatable({
		_rate = rate,
		_burst = burst or rate,
		_buckets = setmetatable({}, { __mode = "k" }) :: any,
	}, RateLimiter)
end

function RateLimiter.Check(self: RateLimiter, key: any, cost: number?): boolean
	local now = os.clock()
	local bucket = self._buckets[key]
	if not bucket then
		bucket = { tokens = self._burst, last = now }
		self._buckets[key] = bucket
	end
	bucket.tokens = math.min(self._burst, bucket.tokens + (now - bucket.last) * self._rate)
	bucket.last = now
	local price = cost or 1
	if bucket.tokens >= price then
		bucket.tokens -= price
		return true
	end
	return false
end

function RateLimiter.Reset(self: RateLimiter, key: any)
	self._buckets[key] = nil
end

return RateLimiter
