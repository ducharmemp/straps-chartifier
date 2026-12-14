local M = {}

M.QUANTILES = { median = 0.5, p90 = 0.9, p95 = 0.95, p99 = 0.99 }
M.FITS = { linear = true, exponential = true, power = true, logarithmic = true }

function M.quantile(values, p)
  local pos = 1 + (#values - 1) * p
  local i = math.floor(pos)
  local f = pos - i
  if f == 0 then return values[i] end
  return values[i] * (1 - f) + values[math.min(i + 1, #values)] * f
end

function M.sorted(values)
  local out = {}
  for i, v in ipairs(values) do out[i] = v end
  table.sort(out)
  return out
end

function M.sum(values)
  local total = 0
  for _, v in ipairs(values) do total = total + v end
  return total
end

function M.mean(values)
  local n, total = #values, 0
  for _, v in ipairs(values) do total = total + v / n end
  return total
end

local function deviation(values, mean)
  if #values < 2 then return 0 end
  local scale = 0
  for _, v in ipairs(values) do scale = math.max(scale, math.abs(v - mean)) end
  if scale == 0 then return 0 end
  local squares = 0
  for _, v in ipairs(values) do squares = squares + ((v - mean) / scale) ^ 2 end
  return math.sqrt(squares / (#values - 1)) * scale
end

function M.stat(name, values)
  if name == "sum" then return M.sum(values) end
  if name == "mean" then return M.mean(values) end
  if name == "count" then return #values end
  local sorted = M.sorted(values)
  if name == "min" then return sorted[1] end
  if name == "max" then return sorted[#sorted] end
  return M.quantile(sorted, M.QUANTILES[name])
end

function M.summary(values)
  local sorted = M.sorted(values)
  local mean = M.mean(values)
  return {
    n = #values, min = sorted[1], max = sorted[#sorted], sum = M.sum(values), mean = mean,
    median = M.quantile(sorted, 0.5), p90 = M.quantile(sorted, 0.9), p95 = M.quantile(sorted, 0.95),
    p99 = M.quantile(sorted, 0.99), sd = deviation(values, mean),
  }
end

local function regress(xs, ys)
  local n = #xs
  local mx, my = M.mean(xs), M.mean(ys)
  local sxx, sxy, syy = 0, 0, 0
  for i = 1, n do
    local dx, dy = xs[i] - mx, ys[i] - my
    sxx, sxy, syy = sxx + dx * dx, sxy + dx * dy, syy + dy * dy
  end
  local b = sxy / sxx
  local a = my - b * mx
  local r2 = syy == 0 and 1 or (sxy * sxy) / (sxx * syy)
  return a, b, r2
end

function M.fit(kind, xs, ys)
  local tx, ty = {}, {}
  for i = 1, #xs do
    tx[i] = (kind == "power" or kind == "logarithmic") and math.log(xs[i]) or xs[i]
    ty[i] = (kind == "exponential" or kind == "power") and math.log(ys[i]) or ys[i]
  end
  local a, b, r2 = regress(tx, ty)
  local fit = { kind = kind, b = b, r2 = r2 }
  if kind == "linear" then
    fit.a, fit.predict = a, function(x) return a + b * x end
  elseif kind == "logarithmic" then
    fit.a, fit.predict = a, function(x) if x > 0 then return a + b * math.log(x) end end
  elseif kind == "exponential" then
    fit.a, fit.ln_a = math.exp(a), a
    fit.predict = function(x) return math.exp(a + b * x) end
  else
    fit.a, fit.ln_a = math.exp(a), a
    fit.predict = function(x) if x > 0 then return math.exp(a + b * math.log(x)) end end
  end
  return fit
end

function M.moving_average(values, window)
  local out = {}
  for i = window, #values do
    local total = 0
    for j = i - window + 1, i do total = total + values[j] / window end
    out[i] = total
  end
  return out
end

function M.number(v)
  local s = ("%.6g"):format(v)
  if s == "-0" then return "0" end
  return s
end

local function signed(v)
  local s = M.number(v)
  if s:sub(1, 1) == "-" then return " − " .. s:sub(2) end
  return " + " .. s
end

function M.describe(fit)
  local a, b = M.number(fit.a), fit.b
  if fit.ln_a and (fit.a == 0 or fit.a == math.huge) then
    if fit.kind == "exponential" then return "y = e^(" .. M.number(fit.ln_a) .. signed(b) .. "·x)" end
    return "y = e^(" .. M.number(fit.ln_a) .. signed(b) .. "·ln(x))"
  end
  if fit.kind == "linear" then return "y = " .. a .. signed(b) .. "·x" end
  if fit.kind == "logarithmic" then return "y = " .. a .. signed(b) .. "·ln(x)" end
  if fit.kind == "exponential" then return "y = " .. a .. "·e^(" .. M.number(b) .. "·x)" end
  return "y = " .. a .. "·x^" .. M.number(b)
end

return M
