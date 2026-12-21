-- Inventory.lua: what each character's bags and bank held, saved for the others to see.
-- Issue #57 (December 20): the save at logout read the bags as empty and wiped them.
local T = ...
local ns = T.ns

local real = C_Container
-- bags = { [bag] = { size, { itemID, count }, ... } }
local function withBags(bags, fn)
  C_Container = {
    GetContainerNumSlots = function(bag) return bags[bag] and bags[bag][1] or 0 end,
    GetContainerItemInfo = function(bag, slot)
      local i = bags[bag] and bags[bag][slot + 1]
      return i and { itemID = i[1], stackCount = i[2] } or nil
    end,
  }
  local ok, err = pcall(fn, bags)
  C_Container = real
  T.runTimers()
  if not ok then error(err, 0) end
end
local function saved() return ns.db.inventory[ns.CharKey()] end
local function change() T.fire("BAG_UPDATE_DELAYED"); T.runTimers() end

T.test("Bags are saved after a change, and logging out keeps them", function()
  withBags({ [0] = { 16, { 50001, 20 }, { 50001, 5 }, { 50002 } } }, function(bags)
    change()
    T.same(saved().bags, { [50001] = 25, [50002] = 1 })
    bags[0] = { 16 }                 -- (the game's answer at logout: slots, nothing in them)
    T.fire("PLAYER_LOGOUT")
    T.same(saved().bags, { [50001] = 25, [50002] = 1 })
    bags[0] = nil                    -- (or no slots at all)
    T.fire("PLAYER_LOGOUT")
    T.same(saved().bags, { [50001] = 25, [50002] = 1 })
  end)
end)

T.test("Logging out right after a change: a real reading is saved, an empty one isn't", function()
  withBags({ [0] = { 16, { 50001, 20 } } }, function(bags)
    change()
    bags[0] = { 16, { 50001, 7 } }
    T.fire("BAG_UPDATE_DELAYED")
    T.fire("PLAYER_LOGOUT")
    T.same(saved().bags, { [50001] = 7 })
    bags[0] = { 16 }
    T.fire("PLAYER_LOGOUT")
    T.same(saved().bags, { [50001] = 7 })
  end)
end)

T.test("Bags really emptied while playing are saved as empty; bags not loaded aren't", function()
  withBags({ [0] = { 16, { 50001, 20 } } }, function(bags)
    change()
    bags[0] = nil
    change()
    T.same(saved().bags, { [50001] = 20 })
    bags[0] = { 16 }
    change()
    T.same(saved().bags, {})
  end)
end)

T.test("Closing the bank once the game has put it away keeps what it held", function()
  local BANK = Enum and Enum.BagIndex and Enum.BagIndex.Bank or -1
  withBags({ [0] = { 16 }, [BANK] = { 24, { 50003, 9 } } }, function(bags)
    T.fire("BANKFRAME_OPENED"); T.runTimers()
    T.same(saved().bank, { [50003] = 9 })
    bags[BANK] = nil
    T.fire("BANKFRAME_CLOSED")
    T.same(saved().bank, { [50003] = 9 })
  end)
end)
