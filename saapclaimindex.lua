local RS = game:GetService("ReplicatedStorage")
local Remotes = require(RS.Shared.Modules.Remotes)
local MutationConfig = require(RS.Shared.Configs.MutationConfig)
local ClaimReward = Remotes.Get("Index", "ClaimReward")

local claimed, cash, speed = 0, 0, 0

local function drain(mutation)
	for _ = 1, 40 do
		local ok, success, _, amount, rewards = pcall(function()
			return ClaimReward:Invoke(nil, nil, mutation)
		end)

		if not ok or success ~= true then return end

		local n = tonumber(amount) or 0
		if n <= 0 then return end

		claimed = claimed + n
		if type(rewards) == "table" then
			cash = cash + (tonumber(rewards.Cash) or 0)
			speed = speed + (tonumber(rewards.Speed) or 0)
		end
		task.wait(0.35)
	end
end

drain(nil)
for _, mutation in ipairs(MutationConfig.Order or {}) do
	drain(mutation)
	task.wait(0.35)
end

print(string.format("[IDX] claimed %d | cash +%s | speed +%s", claimed, tostring(cash), tostring(speed)))
