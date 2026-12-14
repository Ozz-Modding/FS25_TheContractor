-- The mod's own mobile workshop (xml/mobileWorkshop.xml): a tool box, a
-- vehicle a player carries or straps on a trailer, that opens vanilla's
-- Workshop screen as a mobile workshop for the machines round it, as
-- FS25_MobileServiceKit's (refs/) does. Its VehicleSellingPoint is vanilla's,
-- so customers' machines (100, 101) show in it through
-- TheContractorRepairContracts' hook on VehicleSellingPoint, as in any other
-- workshop. The triggers are local on every machine and the screen's
-- actions are vanilla's, so there's nothing to sync.

TCVehicleWorkshop = {}
TCVehicleWorkshop.MOD_NAME = g_currentModName
TCVehicleWorkshop.SPEC_NAME = "spec_" .. g_currentModName .. ".vehicleWorkshop"

function TCVehicleWorkshop.prerequisitesPresent(specializations)
    return true
end

function TCVehicleWorkshop.initSpecialization()
    local schema = Vehicle.xmlSchema
    schema:setXMLSpecializationType("TCVehicleWorkshop")
    VehicleSellingPoint.registerXMLPaths(schema, "vehicle.vehicleWorkshop.sellingPoint")
    schema:setXMLSpecializationType()
end

function TCVehicleWorkshop.registerOverwrittenFunctions(vehicleType)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "setOwnerFarmId", TCVehicleWorkshop.setOwnerFarmId)
end

function TCVehicleWorkshop.registerEventListeners(vehicleType)
    SpecializationUtil.registerEventListener(vehicleType, "onLoad", TCVehicleWorkshop)
    SpecializationUtil.registerEventListener(vehicleType, "onDelete", TCVehicleWorkshop)
end

function TCVehicleWorkshop:onLoad(savegame)
    local spec = self[TCVehicleWorkshop.SPEC_NAME]
    spec.sellingPoint = VehicleSellingPoint.new()
    spec.sellingPoint:load(self.components, self.xmlFile, "vehicle.vehicleWorkshop.sellingPoint", self.i3dMappings)
    spec.sellingPoint:setOwnerFarmId(self:getOwnerFarmId())
    -- The vehicle trigger is centred on the tool box, so it takes in the box
    -- itself: this selling point leaves it out of its own list.
    spec.sellingPoint.tcToolBox = self
    spec.sellingPoint.determineCurrentVehicles = TCVehicleWorkshop.determineCurrentVehicles
end

-- Vanilla's list (looked up on the class each call, so it's the one
-- TheContractorRepairContracts' hook wraps) without the tool box.
function TCVehicleWorkshop.determineCurrentVehicles(sellingPoint)
    local vehicles = VehicleSellingPoint.determineCurrentVehicles(sellingPoint)
    for i = #vehicles, 1, -1 do
        if vehicles[i] == sellingPoint.tcToolBox then
            table.remove(vehicles, i)
        end
    end
    return vehicles
end

function TCVehicleWorkshop:onDelete()
    local spec = self[TCVehicleWorkshop.SPEC_NAME]
    if spec ~= nil and spec.sellingPoint ~= nil then
        spec.sellingPoint:delete()
        spec.sellingPoint = nil
    end
end

-- The workshop's icon and who it's for follow the tool box's owner.
function TCVehicleWorkshop:setOwnerFarmId(superFunc, farmId, noEventSend)
    superFunc(self, farmId, noEventSend)
    local spec = self[TCVehicleWorkshop.SPEC_NAME]
    if spec ~= nil and spec.sellingPoint ~= nil then
        spec.sellingPoint:setOwnerFarmId(farmId)
    end
end
