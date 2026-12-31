TheContractor = {}
TheContractor.dir = g_currentModDirectory
TheContractor.modName = g_currentModName
TheContractor.SaveKey = "TheContractor"

-- Published on every machine whenever one of our events is received or the
-- server broadcasts one: something the menu shows may have changed, so an
-- open menu redraws (MenuContractor:onDataUpdated). See
-- src/util/TCDataUpdated.lua.
MessageType.TC_DATA_UPDATED = nextMessageTypeId()

source(TheContractor.dir .. "src/util/TCLog.lua")
-- First, so the switch is read before anything logs.
TCLog.load()

source(TheContractor.dir .. "src/extensions/TCI18NExtension.lua")
source(TheContractor.dir .. "src/util/DisableVanillaContracts.lua")
source(TheContractor.dir .. "src/util/TCFreezeNPCFieldwork.lua")
source(TheContractor.dir .. "src/util/TCFarmlandOwner.lua")
source(TheContractor.dir .. "src/util/TCYardDoors.lua")
source(TheContractor.dir .. "src/util/TCMapBounds.lua")
source(TheContractor.dir .. "src/util/TCEquipmentClass.lua")
source(TheContractor.dir .. "src/util/TCBallast.lua")
source(TheContractor.dir .. "src/util/TCBaleLoaderCargo.lua")
source(TheContractor.dir .. "src/util/TCCropPrediction.lua")
source(TheContractor.dir .. "src/util/TCJobProgress.lua")
source(TheContractor.dir .. "src/util/TCStaffDrivenJobs.lua")
source(TheContractor.dir .. "src/util/TCJobFuel.lua")
source(TheContractor.dir .. "src/util/TCEquipmentVisibility.lua")
source(TheContractor.dir .. "src/util/TCTrailerLoad.lua")
source(TheContractor.dir .. "src/util/TCFieldPreparation.lua")
source(TheContractor.dir .. "src/util/TCFieldAccess.lua")
source(TheContractor.dir .. "src/util/TCJobFieldMask.lua")
source(TheContractor.dir .. "src/util/TCTedderAI.lua")
source(TheContractor.dir .. "src/util/TCPrecisionFarming.lua")
source(TheContractor.dir .. "src/util/TCSoilFertilizer.lua")
source(TheContractor.dir .. "src/util/TCMoistureSystem.lua")
source(TheContractor.dir .. "src/util/TCVehicleLock.lua")
source(TheContractor.dir .. "src/util/TCJobSiteSetup.lua")
source(TheContractor.dir .. "src/util/TCHitchExplain.lua")
source(TheContractor.dir .. "src/util/TCJobReport.lua")
source(TheContractor.dir .. "src/util/TCFolding.lua")
-- Before TCParking: what a zone (258, PlaceableTCZone) is, by its role.
source(TheContractor.dir .. "src/placeables/PlaceableTCParkingSlot.lua")
source(TheContractor.dir .. "src/placeables/PlaceableTCRepairZone.lua")
source(TheContractor.dir .. "src/util/TCPlaceableList.lua")
source(TheContractor.dir .. "src/util/TCParking.lua")
source(TheContractor.dir .. "src/util/TCZoneOutlines.lua")
source(TheContractor.dir .. "src/util/TCYardBays.lua")
source(TheContractor.dir .. "src/util/TCParkingSlotFilter.lua")
source(TheContractor.dir .. "src/util/TCZoneSetup.lua")
source(TheContractor.dir .. "src/util/TCZonePort.lua")
source(TheContractor.dir .. "src/util/TCConstructionOrder.lua")
source(TheContractor.dir .. "src/util/TCTippedTrailerActivatable.lua")
source(TheContractor.dir .. "src/util/TCAuctionLotActivatable.lua")
source(TheContractor.dir .. "src/util/TCHaulage.lua")
source(TheContractor.dir .. "src/util/TCCropSilo.lua")
source(TheContractor.dir .. "src/util/TCRealisticSeeder.lua")
source(TheContractor.dir .. "src/util/TCJobSupplies.lua")
source(TheContractor.dir .. "src/util/TCNoHelperBuying.lua")
source(TheContractor.dir .. "src/util/TCSupplyStock.lua")
source(TheContractor.dir .. "src/util/TCADSStock.lua")
source(TheContractor.dir .. "src/util/TCADSWorkshop.lua")
source(TheContractor.dir .. "src/util/TCADSWorkerRefusal.lua")
source(TheContractor.dir .. "src/util/TCADSRepairContracts.lua")
source(TheContractor.dir .. "src/util/TCRepairChecklist.lua")
source(TheContractor.dir .. "src/util/TCADSUsedLots.lua")
source(TheContractor.dir .. "src/util/TCServiceVehicleMods.lua")
source(TheContractor.dir .. "src/util/TCStandingSpotActivatable.lua")
-- 130: Shift+R sets up spots and zones (after TCZoneSetup and the spots').
source(TheContractor.dir .. "src/util/TCCustomizePrompt.lua")
source(TheContractor.dir .. "src/util/TCJobConsequences.lua")
source(TheContractor.dir .. "src/util/TCVehicleCondition.lua")
source(TheContractor.dir .. "src/util/TCVehicleIds.lua")
source(TheContractor.dir .. "src/util/TCDataUpdated.lua")
source(TheContractor.dir .. "src/util/TCStoreConfigurations.lua")
source(TheContractor.dir .. "src/util/TCWorkerFieldSpeed.lua")
source(TheContractor.dir .. "src/util/TCAutoDrive.lua")
source(TheContractor.dir .. "src/util/TCCourseplay.lua")
source(TheContractor.dir .. "src/util/TCFollowMe.lua")
source(TheContractor.dir .. "src/util/TCManualAttach.lua")
source(TheContractor.dir .. "src/util/TCAttachImplementsManually.lua")
source(TheContractor.dir .. "src/util/TCEconomyScale.lua")
source(TheContractor.dir .. "src/util/TCSupplyPrices.lua")
source(TheContractor.dir .. "src/util/TCCalendar.lua")
source(TheContractor.dir .. "src/util/TCCalendarChange.lua")
source(TheContractor.dir .. "src/util/TCCalendarHistory.lua")
source(TheContractor.dir .. "src/util/TCSignImages.lua")
source(TheContractor.dir .. "src/util/TCCustomNames.lua")
source(TheContractor.dir .. "src/util/TCCompanyLogo.lua")
-- Now, not in loadMap: the signs' store items list signs/ before the map
-- loads, so the examples have to be there already.
TCCompanyLogo.createSettingsFolder()
-- 258: the zone's construction brush, now, as its store item names it. In a
-- mod the manager puts the mod's name before the type's and class's, and
-- sources the file itself.
g_constructionBrushTypeManager:addBrushType("tcZone", "TCZoneBrush", TheContractor.dir .. "src/brush/TCZoneBrush.lua",
    TheContractor.modName)
source(TheContractor.dir .. "src/util/TCConsole.lua")
source(TheContractor.dir .. "src/util/TCWorkerAppearance.lua")
source(TheContractor.dir .. "src/util/TCFaceAges.lua")
source(TheContractor.dir .. "src/util/TCNames.lua")
source(TheContractor.dir .. "src/util/TCNameReroll.lua")
source(TheContractor.dir .. "src/util/TCFarmerReroll.lua")
source(TheContractor.dir .. "src/util/TCAINotifications.lua")
source(TheContractor.dir .. "src/util/TCAIRestart.lua")
source(TheContractor.dir .. "src/util/TCAICourseResume.lua")
source(TheContractor.dir .. "src/util/TCAICourseTurns.lua")
source(TheContractor.dir .. "src/util/TCIdleStaff.lua")
source(TheContractor.dir .. "src/util/TCYardFarmers.lua")
source(TheContractor.dir .. "src/util/TCFarmerYardSpots.lua")
source(TheContractor.dir .. "src/util/TCShelter.lua")
source(TheContractor.dir .. "src/util/TCYardMapAction.lua")
source(TheContractor.dir .. "src/util/TCLeaseMapAction.lua")
source(TheContractor.dir .. "src/util/TCFieldsMapAction.lua")
source(TheContractor.dir .. "src/util/TCLandLeaseHooks.lua")
source(TheContractor.dir .. "src/util/TCJoyriderRuts.lua")
source(TheContractor.dir .. "src/util/TCSiteClearance.lua")
source(TheContractor.dir .. "src/util/TCBinBagSquash.lua")
source(TheContractor.dir .. "src/util/TCDebris.lua")
source(TheContractor.dir .. "src/util/TCFigures.lua")
source(TheContractor.dir .. "src/util/TCObserverSeats.lua")
source(TheContractor.dir .. "src/util/TCObserverEdge.lua")
source(TheContractor.dir .. "src/util/TCRideAlong.lua")
-- 220: passenger seats set up by the player (the vehicles, and the editor).
source(TheContractor.dir .. "src/util/TCPassengerSeats.lua")
source(TheContractor.dir .. "src/util/TCSeatEditor.lua")
source(TheContractor.dir .. "src/util/TCAuctionCrowd.lua")
source(TheContractor.dir .. "src/util/TCVergeScan.lua")
source(TheContractor.dir .. "src/util/TCFieldIds.lua")
source(TheContractor.dir .. "src/util/TCFieldScan.lua")
source(TheContractor.dir .. "src/util/TCFieldScanDebug.lua")
source(TheContractor.dir .. "src/util/TCFieldCourseDebug.lua")
source(TheContractor.dir .. "src/util/TCBalerAI.lua")
source(TheContractor.dir .. "src/util/TCHedges.lua")
source(TheContractor.dir .. "src/util/TCVergeMap.lua")
source(TheContractor.dir .. "src/util/TCVergeGuide.lua")
source(TheContractor.dir .. "src/util/TCMenuKey.lua")
source(TheContractor.dir .. "src/util/TCSeatTypes.lua")
source(TheContractor.dir .. "src/util/TCSeatedFigure.lua")
source(TheContractor.dir .. "src/util/TCAuctionLayout.lua")
source(TheContractor.dir .. "src/util/TCAuctionScene.lua")
source(TheContractor.dir .. "src/util/TCAuctionProps.lua")
source(TheContractor.dir .. "src/util/TCAuctionSigns.lua")
source(TheContractor.dir .. "src/util/TCShowSite.lua")
source(TheContractor.dir .. "src/util/TCShowScene.lua")
source(TheContractor.dir .. "src/util/TCRealisticLivestock.lua")
source(TheContractor.dir .. "src/util/TCShowAnimals.lua")
source(TheContractor.dir .. "src/util/TCShowClasses.lua")
source(TheContractor.dir .. "src/util/TCShowPens.lua")
source(TheContractor.dir .. "src/util/TCShowRing.lua")
source(TheContractor.dir .. "src/util/TCShowPenTrailers.lua")
source(TheContractor.dir .. "src/util/TCShowDisplayTrailer.lua")
source(TheContractor.dir .. "src/util/TCShowAnimalAnimation.lua")
source(TheContractor.dir .. "src/util/TCShowJudging.lua")
source(TheContractor.dir .. "src/util/TCPloughScore.lua")
source(TheContractor.dir .. "src/util/TCPloughTrial.lua")
source(TheContractor.dir .. "src/util/TCPloughMatch.lua")
source(TheContractor.dir .. "src/util/TCPloughAI.lua")
source(TheContractor.dir .. "src/util/TCFarmerFieldAI.lua")
source(TheContractor.dir .. "src/util/TCLeasedKit.lua")
source(TheContractor.dir .. "src/util/TCShowWorker.lua")
source(TheContractor.dir .. "src/util/TCPloughPlotActivatable.lua")
source(TheContractor.dir .. "src/util/TCShowStands.lua")
source(TheContractor.dir .. "src/util/TCShowDayOff.lua")
source(TheContractor.dir .. "src/util/TCConversation.lua")
source(TheContractor.dir .. "src/util/TCShowStandsWorld.lua")
-- 130: talking to staff on their spots and farmers in their yards.
source(TheContractor.dir .. "src/util/TCYardTalk.lua")
source(TheContractor.dir .. "src/util/TCYardTalkWorld.lua")
source(TheContractor.dir .. "src/util/TCBreedersPen.lua")
source(TheContractor.dir .. "src/util/TCBreedersPenWorld.lua")
source(TheContractor.dir .. "src/util/TCHirePurchase.lua")
source(TheContractor.dir .. "src/util/TCSaveReader.lua")
source(TheContractor.dir .. "src/util/TCModLoader.lua")
source(TheContractor.dir .. "src/util/TCCompanyImport.lua")
source(TheContractor.dir .. "src/util/TCShowDealers.lua")
source(TheContractor.dir .. "src/util/TCShowDealerWorld.lua")
source(TheContractor.dir .. "src/util/TCShowCandidates.lua")
source(TheContractor.dir .. "src/util/TCShowCandidateWorld.lua")
source(TheContractor.dir .. "src/util/TCPloughRepWorld.lua")
source(TheContractor.dir .. "src/util/TCShowStewardWorld.lua")
source(TheContractor.dir .. "src/util/TCShowThrow.lua")
source(TheContractor.dir .. "src/util/TCShowBall.lua")
source(TheContractor.dir .. "src/util/TCShowThrowWorld.lua")
source(TheContractor.dir .. "src/util/TCAuctionAttendance.lua")
source(TheContractor.dir .. "src/util/TCLotInspections.lua")
source(TheContractor.dir .. "src/util/TCAuctionLotHud.lua")
source(TheContractor.dir .. "src/util/TCRepairChecklistHud.lua")
source(TheContractor.dir .. "src/util/TCProtestLayout.lua")
source(TheContractor.dir .. "src/util/TCProtestCrowd.lua")
source(TheContractor.dir .. "src/util/TCCrowdSound.lua")
source(TheContractor.dir .. "src/util/TCFallenTreeBlocks.lua")
source(TheContractor.dir .. "src/util/TCJobHotspots.lua")
source(TheContractor.dir .. "src/util/TCJobTag.lua")
source(TheContractor.dir .. "src/util/TCYardLabels.lua")
source(TheContractor.dir .. "src/util/TCJobHud.lua")
source(TheContractor.dir .. "src/util/TCFarmDeletion.lua")
source(TheContractor.dir .. "src/util/TCVehicleReplace.lua")
-- 254: hooks vanilla's animal triggers before the map loads them.
source(TheContractor.dir .. "src/util/TCAnimalDealers.lua")
source(TheContractor.dir .. "src/util/TCJobList.lua")
source(TheContractor.dir .. "src/gui/TCWorkerPortrait.lua")
source(TheContractor.dir .. "src/gui/TCTooltip.lua")
source(TheContractor.dir .. "src/gui/MenuContractor.lua")
source(TheContractor.dir .. "src/gui/TCSettingsMenu.lua")
source(TheContractor.dir .. "src/gui/TCAdvertisingDialog.lua")
source(TheContractor.dir .. "src/gui/TCBaleAdvertDialog.lua")
source(TheContractor.dir .. "src/gui/TCBaleSupplyDialog.lua")
source(TheContractor.dir .. "src/gui/TCBuyBalesDialog.lua")
source(TheContractor.dir .. "src/gui/TCLeaseDialog.lua")
source(TheContractor.dir .. "src/gui/TCManageLeaseDialog.lua")
source(TheContractor.dir .. "src/gui/TCLetDialog.lua")
source(TheContractor.dir .. "src/gui/TCManageLettingDialog.lua")
source(TheContractor.dir .. "src/gui/TCDriverPickerDialog.lua")
source(TheContractor.dir .. "src/gui/TCWardrobe.lua")
source(TheContractor.dir .. "src/gui/TCEditPersonDialog.lua")
source(TheContractor.dir .. "src/gui/TCCreateCompanyDialog.lua")
source(TheContractor.dir .. "src/gui/TCConfigureCompanyDialog.lua")
source(TheContractor.dir .. "src/gui/TCImportCompanyDialog.lua")
source(TheContractor.dir .. "src/gui/TCParkingSlotDialog.lua")
source(TheContractor.dir .. "src/gui/TCParkingDialog.lua")
source(TheContractor.dir .. "src/gui/TCJobDetailsDialog.lua")
source(TheContractor.dir .. "src/gui/TCQuoteDialog.lua")
source(TheContractor.dir .. "src/gui/TCAuctionLotDialog.lua")
source(TheContractor.dir .. "src/gui/TCFarmerFleetDialog.lua")
source(TheContractor.dir .. "src/gui/TCShowEntryDialog.lua")
source(TheContractor.dir .. "src/gui/TCDevDialog.lua")
source(TheContractor.dir .. "src/gui/TCFaceAgeDialog.lua")
source(TheContractor.dir .. "src/hud/TCInboxHUD.lua")
source(TheContractor.dir .. "src/business/Settings.lua")
source(TheContractor.dir .. "src/business/SeatSetup.lua")
source(TheContractor.dir .. "src/business/PendingImports.lua")
source(TheContractor.dir .. "src/business/Reputation.lua")
source(TheContractor.dir .. "src/business/Quotes.lua")
source(TheContractor.dir .. "src/business/Job.lua")
source(TheContractor.dir .. "src/business/Jobs.lua")
source(TheContractor.dir .. "src/business/JobGeneration.lua")
source(TheContractor.dir .. "src/business/Worker.lua")
source(TheContractor.dir .. "src/business/Staff.lua")
source(TheContractor.dir .. "src/business/Allocation.lua")
source(TheContractor.dir .. "src/business/Observers.lua")
source(TheContractor.dir .. "src/business/Dispatch.lua")
source(TheContractor.dir .. "src/business/Watchdog.lua")
source(TheContractor.dir .. "src/business/Cooldown.lua")
source(TheContractor.dir .. "src/business/Company.lua")
source(TheContractor.dir .. "src/business/Advertising.lua")
source(TheContractor.dir .. "src/business/Drivers.lua")
source(TheContractor.dir .. "src/business/Notices.lua")
source(TheContractor.dir .. "src/business/Holidays.lua")
source(TheContractor.dir .. "src/business/Finances.lua")
source(TheContractor.dir .. "src/business/Inbox.lua")
source(TheContractor.dir .. "src/business/Overheads.lua")
source(TheContractor.dir .. "src/business/Claims.lua")
source(TheContractor.dir .. "src/business/Association.lua")
source(TheContractor.dir .. "src/business/HealthSafety.lua")
source(TheContractor.dir .. "src/business/Training.lua")
source(TheContractor.dir .. "src/business/Morale.lua")
source(TheContractor.dir .. "src/business/PayReviews.lua")
source(TheContractor.dir .. "src/business/Strikes.lua")
source(TheContractor.dir .. "src/business/Office.lua")
source(TheContractor.dir .. "src/business/Workshop.lua")
source(TheContractor.dir .. "src/business/WorkingHours.lua")
source(TheContractor.dir .. "src/business/Breaks.lua")
source(TheContractor.dir .. "src/business/Logbook.lua")
source(TheContractor.dir .. "src/business/Parking.lua")
source(TheContractor.dir .. "src/business/RandomEvents.lua")
source(TheContractor.dir .. "src/business/MachineryInsurance.lua")
-- 223: the guard dog, asked by both thefts (255: Pro Dog Life's too).
source(TheContractor.dir .. "src/util/TCProDogLife.lua")
source(TheContractor.dir .. "src/util/TCDoghouse.lua")
-- 239: animals in farmers' yards (shown near, filled on the server).
source(TheContractor.dir .. "src/business/YardHerds.lua")
source(TheContractor.dir .. "src/business/Theft.lua")
source(TheContractor.dir .. "src/business/Joyriders.lua")
source(TheContractor.dir .. "src/business/FlyTipping.lua")
source(TheContractor.dir .. "src/business/DieselTheft.lua")
source(TheContractor.dir .. "src/business/GoodNews.lua")
source(TheContractor.dir .. "src/business/JobNews.lua")
source(TheContractor.dir .. "src/business/RoadAccident.lua")
source(TheContractor.dir .. "src/business/TippedTrailer.lua")
source(TheContractor.dir .. "src/business/CropSpill.lua")
source(TheContractor.dir .. "src/business/SprayDrift.lua")
source(TheContractor.dir .. "src/business/Poaching.lua")
source(TheContractor.dir .. "src/business/Injury.lua")
source(TheContractor.dir .. "src/business/FallenTree.lua")
source(TheContractor.dir .. "src/business/RoadsideVerges.lua")
source(TheContractor.dir .. "src/business/RoadSalting.lua")
source(TheContractor.dir .. "src/business/Protest.lua")
source(TheContractor.dir .. "src/business/CourtesyVehicle.lua")
source(TheContractor.dir .. "src/business/RepairContracts.lua")
source(TheContractor.dir .. "src/business/FieldBreakdowns.lua")
source(TheContractor.dir .. "src/business/Yards.lua")
source(TheContractor.dir .. "src/business/FarmerSplit.lua")
source(TheContractor.dir .. "src/business/Farmers.lua")
source(TheContractor.dir .. "src/business/FarmerFleet.lua")
source(TheContractor.dir .. "src/business/FarmersAtWork.lua")
source(TheContractor.dir .. "src/business/Relationships.lua")
source(TheContractor.dir .. "src/business/Goodwill.lua")
source(TheContractor.dir .. "src/business/LandLeases.lua")
source(TheContractor.dir .. "src/business/LandLettings.lua")
source(TheContractor.dir .. "src/business/Fields.lua")
source(TheContractor.dir .. "src/business/LandOffers.lua")
source(TheContractor.dir .. "src/business/LendRequests.lua")
source(TheContractor.dir .. "src/business/FarmerFavours.lua")
source(TheContractor.dir .. "src/business/YardBales.lua")
source(TheContractor.dir .. "src/business/BaleAdverts.lua")
source(TheContractor.dir .. "src/business/BaleSupply.lua")
source(TheContractor.dir .. "src/business/BaleSales.lua")
source(TheContractor.dir .. "src/business/YardHaul.lua")
source(TheContractor.dir .. "src/business/YardPallets.lua")
source(TheContractor.dir .. "src/business/YardAnimals.lua")
source(TheContractor.dir .. "src/business/Transport.lua")
source(TheContractor.dir .. "src/business/Materials.lua")
source(TheContractor.dir .. "src/business/Silage.lua")
source(TheContractor.dir .. "src/business/EmergencyRefuel.lua")
source(TheContractor.dir .. "src/business/FarmerLandChanges.lua")
source(TheContractor.dir .. "src/business/AuctionSite.lua")
source(TheContractor.dir .. "src/business/AuctionSigns.lua")
source(TheContractor.dir .. "src/business/PublicEvents.lua")
source(TheContractor.dir .. "src/business/EventDay.lua")
source(TheContractor.dir .. "src/business/Auctions.lua")
source(TheContractor.dir .. "src/business/OpenDay.lua")
source(TheContractor.dir .. "src/business/ShowSite.lua")
source(TheContractor.dir .. "src/business/Show.lua")
source(TheContractor.dir .. "src/business/ShowLivestock.lua")
source(TheContractor.dir .. "src/business/PloughingMatch.lua")
source(TheContractor.dir .. "src/business/ShowWorker.lua")
source(TheContractor.dir .. "src/business/ShowStands.lua")
source(TheContractor.dir .. "src/business/ShowDayOff.lua")
source(TheContractor.dir .. "src/business/BreedersPen.lua")
source(TheContractor.dir .. "src/business/ShowDealers.lua")
source(TheContractor.dir .. "src/business/ShowThrow.lua")
source(TheContractor.dir .. "src/business/YardTalk.lua")
source(TheContractor.dir .. "src/business/AuctionSale.lua")
source(TheContractor.dir .. "src/business/Agency.lua")
source(TheContractor.dir .. "src/util/TCOwnFieldJobs.lua")
source(TheContractor.dir .. "src/util/TCOwnJobPosting.lua")
source(TheContractor.dir .. "src/events/TCInitialClientStateEvent.lua")
source(TheContractor.dir .. "src/events/TCSettingsEvent.lua")
source(TheContractor.dir .. "src/events/TCCreateCompanyEvent.lua")
source(TheContractor.dir .. "src/events/TCConfigureCompanyEvent.lua")
source(TheContractor.dir .. "src/events/TCReputationChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCJobCreatedEvent.lua")
source(TheContractor.dir .. "src/events/TCJobStateChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCJobTravellingEvent.lua")
source(TheContractor.dir .. "src/events/TCJobDeliveryEvent.lua")
source(TheContractor.dir .. "src/events/TCJobProgressEvent.lua")
source(TheContractor.dir .. "src/events/TCSilageTargetEvent.lua")
source(TheContractor.dir .. "src/events/TCVergeSectionEvent.lua")
source(TheContractor.dir .. "src/events/TCJobSupplyStatusEvent.lua")
source(TheContractor.dir .. "src/events/TCJobServicedEvent.lua")
source(TheContractor.dir .. "src/events/TCJobMissedEvent.lua")
source(TheContractor.dir .. "src/events/TCJobRemovedEvent.lua")
source(TheContractor.dir .. "src/events/TCJobDatesChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCCalendarChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCCalendarHistoryEvent.lua")
source(TheContractor.dir .. "src/events/TCConsoleEvent.lua")
source(TheContractor.dir .. "src/events/TCRespondToJobOfferEvent.lua")
source(TheContractor.dir .. "src/events/TCJobNegotiationUpdatedEvent.lua")
source(TheContractor.dir .. "src/events/TCPurchaseAdvertisingEvent.lua")
source(TheContractor.dir .. "src/events/TCAdvertisingStateChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCHireWorkerEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerHiredEvent.lua")
source(TheContractor.dir .. "src/events/TCStaffCandidateAddedEvent.lua")
source(TheContractor.dir .. "src/events/TCStaffCandidateRemovedEvent.lua")
source(TheContractor.dir .. "src/events/TCReleaseWorkerEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerReleasedEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerStatusChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerGrewEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerProgressEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkersAgedEvent.lua")
source(TheContractor.dir .. "src/events/TCAllocateJobEvent.lua")
source(TheContractor.dir .. "src/events/TCUnallocateJobEvent.lua")
source(TheContractor.dir .. "src/events/TCSetObserversEvent.lua")
source(TheContractor.dir .. "src/events/TCTakeOverJobEvent.lua")
source(TheContractor.dir .. "src/events/TCJobAllocatedEvent.lua")
source(TheContractor.dir .. "src/events/TCJobCompletedEvent.lua")
source(TheContractor.dir .. "src/events/TCDispatchFailedEvent.lua")
source(TheContractor.dir .. "src/events/TCWatchdogInterventionEvent.lua")
source(TheContractor.dir .. "src/events/TCEquipmentCooldownStartedEvent.lua")
source(TheContractor.dir .. "src/events/TCEquipmentCooldownEndedEvent.lua")
source(TheContractor.dir .. "src/events/TCEquipmentCooldownReleasedEvent.lua")
source(TheContractor.dir .. "src/events/TCRightTrailerEvent.lua")
source(TheContractor.dir .. "src/events/TCEquipmentVisibilityEvent.lua")
source(TheContractor.dir .. "src/events/TCAssignDriverEvent.lua")
source(TheContractor.dir .. "src/events/TCDriverBindingEvent.lua")
source(TheContractor.dir .. "src/events/TCDriverNoticeEvent.lua")
source(TheContractor.dir .. "src/events/TCShowPlacingEvent.lua")
source(TheContractor.dir .. "src/events/TCNoticePublishedEvent.lua")
source(TheContractor.dir .. "src/events/TCNoticeRemovedEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerRetirementAnnouncedEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerRetiredEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerHolidayChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCInvoiceIssuedEvent.lua")
source(TheContractor.dir .. "src/events/TCInvoiceStatusChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCWriteOffInvoiceEvent.lua")
source(TheContractor.dir .. "src/events/TCFinanceYearStatsEvent.lua")
source(TheContractor.dir .. "src/events/TCMessagePostedEvent.lua")
source(TheContractor.dir .. "src/events/TCMessageRemovedEvent.lua")
source(TheContractor.dir .. "src/events/TCMessageActionEvent.lua")
source(TheContractor.dir .. "src/events/TCOverheadStateEvent.lua")
source(TheContractor.dir .. "src/events/TCOverheadRequestEvent.lua")
source(TheContractor.dir .. "src/events/TCClaimRecordedEvent.lua")
source(TheContractor.dir .. "src/events/TCInsuranceClaimRecordedEvent.lua")
source(TheContractor.dir .. "src/events/TCPursueInvoiceEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerTrainingChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCBookTrainingEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerMoraleChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCGiveBonusEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerPayChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerStrikesEvent.lua")
source(TheContractor.dir .. "src/events/TCPayRiseEvent.lua")
source(TheContractor.dir .. "src/events/TCEditWorkerEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerEditedEvent.lua")
source(TheContractor.dir .. "src/events/TCOfficeRequestEvent.lua")
source(TheContractor.dir .. "src/events/TCOfficeChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerWorkshopEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerDutyEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerBreakEvent.lua")
source(TheContractor.dir .. "src/events/TCWorkerOvertimeEvent.lua")
source(TheContractor.dir .. "src/events/TCLogJobRecordedEvent.lua")
source(TheContractor.dir .. "src/events/TCLogVehicleEntryEvent.lua")
source(TheContractor.dir .. "src/events/TCLogClaimEvent.lua")
source(TheContractor.dir .. "src/events/TCParkingQueuedEvent.lua")
source(TheContractor.dir .. "src/events/TCParkingRemovedEvent.lua")
source(TheContractor.dir .. "src/events/TCParkingNoticeEvent.lua")
source(TheContractor.dir .. "src/events/TCParkAllEvent.lua")
source(TheContractor.dir .. "src/events/TCParkSlotEvent.lua")
source(TheContractor.dir .. "src/events/TCNeverParkEvent.lua")
source(TheContractor.dir .. "src/events/TCProtestDelayEvent.lua")
source(TheContractor.dir .. "src/events/TCProtestDispersedEvent.lua")
source(TheContractor.dir .. "src/events/TCBaleWrongStationEvent.lua")
source(TheContractor.dir .. "src/events/TCCropSiloEvent.lua")
source(TheContractor.dir .. "src/events/TCZoneEvent.lua")
source(TheContractor.dir .. "src/events/TCStandingSpotFilterEvent.lua")
source(TheContractor.dir .. "src/events/TCQuoteEvent.lua")
source(TheContractor.dir .. "src/events/TCRandomEventIncidentEvent.lua")
source(TheContractor.dir .. "src/events/TCYardOverrideEvent.lua")
source(TheContractor.dir .. "src/events/TCYardSpotsEvent.lua")
source(TheContractor.dir .. "src/events/TCFarmersEvent.lua")
source(TheContractor.dir .. "src/events/TCFarmerLandEvent.lua")
source(TheContractor.dir .. "src/events/TCFarmerRetiredEvent.lua")
source(TheContractor.dir .. "src/events/TCEditPersonEvent.lua")
source(TheContractor.dir .. "src/events/TCRerollNamesEvent.lua")
source(TheContractor.dir .. "src/events/TCRerollFarmersEvent.lua")
source(TheContractor.dir .. "src/events/TCFarmerFleetEvent.lua")
source(TheContractor.dir .. "src/events/TCFarmerFleetStatusEvent.lua")
source(TheContractor.dir .. "src/events/TCGoodwillEvent.lua")
source(TheContractor.dir .. "src/events/TCLandLeaseEvent.lua")
source(TheContractor.dir .. "src/events/TCRecalculateFieldsEvent.lua")
source(TheContractor.dir .. "src/events/TCLandLettingEvent.lua")
source(TheContractor.dir .. "src/events/TCEditFarmerMachineEvent.lua")
source(TheContractor.dir .. "src/events/TCRelationshipChangedEvent.lua")
source(TheContractor.dir .. "src/events/TCYardBalesKitEvent.lua")
source(TheContractor.dir .. "src/events/TCBaleAdvertEvent.lua")
source(TheContractor.dir .. "src/events/TCBaleAdvertStateEvent.lua")
source(TheContractor.dir .. "src/events/TCBaleSupplyEvent.lua")
source(TheContractor.dir .. "src/events/TCBaleSupplyStateEvent.lua")
source(TheContractor.dir .. "src/events/TCBaleSalesEvent.lua")
source(TheContractor.dir .. "src/events/TCYardHaulTrailerEvent.lua")
source(TheContractor.dir .. "src/events/TCYardPalletsEvent.lua")
source(TheContractor.dir .. "src/events/TCYardAnimalsEvent.lua")
source(TheContractor.dir .. "src/events/TCTransportEvent.lua")
source(TheContractor.dir .. "src/events/TCRefuelMachineEvent.lua")
source(TheContractor.dir .. "src/events/TCFarmDeletedEvent.lua")
source(TheContractor.dir .. "src/events/TCVehicleReplacedEvent.lua")
source(TheContractor.dir .. "src/events/TCAuctionSiteEvent.lua")
source(TheContractor.dir .. "src/events/TCAuctionSignsEvent.lua")
source(TheContractor.dir .. "src/events/TCAuctionBidEvent.lua")
source(TheContractor.dir .. "src/events/TCAuctionBidsEvent.lua")
source(TheContractor.dir .. "src/events/TCAuctionEvent.lua")
source(TheContractor.dir .. "src/events/TCEventDayEvent.lua")
source(TheContractor.dir .. "src/events/TCShowEvent.lua")
source(TheContractor.dir .. "src/events/TCShowEntryEvent.lua")
source(TheContractor.dir .. "src/events/TCShowLivestockEvent.lua")
source(TheContractor.dir .. "src/events/TCPloughMatchEvent.lua")
source(TheContractor.dir .. "src/events/TCFarmersAtWorkEvent.lua")
source(TheContractor.dir .. "src/events/TCShowWorkerEvent.lua")
source(TheContractor.dir .. "src/events/TCShowStandsEvent.lua")
source(TheContractor.dir .. "src/events/TCShowDayOffEvent.lua")
source(TheContractor.dir .. "src/events/TCShowTalkEvent.lua")
source(TheContractor.dir .. "src/events/TCYardTalkEvent.lua")
source(TheContractor.dir .. "src/events/TCBreedersPenEvent.lua")
source(TheContractor.dir .. "src/events/TCBreederBuyEvent.lua")
source(TheContractor.dir .. "src/events/TCShowDealersEvent.lua")
source(TheContractor.dir .. "src/events/TCShowThrowEvent.lua")
source(TheContractor.dir .. "src/events/TCShowDealerBuyEvent.lua")
source(TheContractor.dir .. "src/events/TCPloughPlotEvent.lua")
source(TheContractor.dir .. "src/events/TCAgencyEvent.lua")
source(TheContractor.dir .. "src/events/TCOwnFieldJobEvent.lua")
source(TheContractor.dir .. "src/events/TCJobPostingEvent.lua")
source(TheContractor.dir .. "src/events/TCSeatSetupEvent.lua")

-- The top-level Contractor page itself stays always-visible (see Company.lua
-- and MenuContractor's Overview tab): "Create Company" has to live somewhere
-- reachable before a company exists, so the page can't be gated on having
-- one without a chicken-and-egg problem. Inbox/Calendar/Staff content is
-- what's actually gated on hasCompany(), from within MenuContractor.
function TheContractor:makeIsContractorMenuEnabledPredicate()
    return function()
        return true
    end
end

function TheContractor:loadMap()
    g_currentMission.TheContractor = self
    self.hasResolvedSavedVehicles = false

    -- 241: the player's own name styles, options of a setting.
    TCCustomNames.load()
    self.Settings = TheContractorSettings.new()
    -- 086: this machine's own display settings.
    self.Settings:loadLocalFile()
    self.Reputation = TheContractorReputation.new()
    self.Jobs = TheContractorJobs.new()
    self.JobGeneration = TheContractorJobGeneration.new()
    self.Staff = TheContractorStaff.new()
    self.Allocation = TheContractorAllocation.new()
    self.Dispatch = TheContractorDispatch.new()
    self.Watchdog = TheContractorWatchdog.new()
    self.Cooldown = TheContractorCooldown.new()
    self.Company = TheContractorCompany.new()
    self.Advertising = TheContractorAdvertising.new()
    self.Drivers = TheContractorDrivers.new()
    self.Notices = TheContractorNotices.new()
    self.Holidays = TheContractorHolidays.new()
    self.Finances = TheContractorFinances.new()
    self.Inbox = TheContractorInbox.new()
    self.Overheads = TheContractorOverheads.new()
    self.Overheads:registerMessageKinds(self.Inbox)
    self.Claims = TheContractorClaims.new()
    self.Claims:register(self.Overheads, self.Inbox)
    self.Association = TheContractorAssociation.new()
    self.Association:register(self.Overheads, self.Inbox)
    self.HealthSafety = TheContractorHealthSafety.new()
    self.HealthSafety:register(self.Overheads)
    self.Training = TheContractorTraining.new()
    self.Training:register(self.Inbox)
    self.Holidays:register(self.Inbox)
    self.Morale = TheContractorMorale.new()
    self.Morale:register(self.Inbox)
    self.PayReviews = TheContractorPayReviews.new()
    self.PayReviews:register(self.Inbox)
    -- 211: strikes against staff.
    self.Strikes = TheContractorStrikes.new()
    self.Strikes:register(self.Inbox)
    -- 201: agency temps.
    self.Agency = TheContractorAgency.new()
    -- 090: the office administrator (057).
    self.Office = TheContractorOffice.new()
    -- 097: working hours and overtime.
    self.WorkingHours = TheContractorWorkingHours.new()
    -- 131: breaks in the working day.
    self.Breaks = TheContractorBreaks.new()
    self.Logbook = TheContractorLogbook.new()
    self.Parking = TheContractorParking.new()
    self.Parking:register(self.Inbox)
    -- 068: event types (069 on) register with it before the save loads, so
    -- their saved incidents find their stages.
    self.RandomEvents = TheContractorRandomEvents.new()
    self.Theft = TheContractorTheft.new()
    -- 070: before Theft, which puts its claim stages in its own.
    self.MachineryInsurance = TheContractorMachineryInsurance.new()
    self.MachineryInsurance:register(self.Overheads, self.Inbox, self.RandomEvents)
    -- 071: before Theft too, for its return stages.
    self.CourtesyVehicle = TheContractorCourtesyVehicle.new()
    self.CourtesyVehicle:register(self.RandomEvents, self.Inbox)
    self.Theft:register(self.RandomEvents, self.Inbox, self.MachineryInsurance, self.CourtesyVehicle)
    self.Joyriders = TheContractorJoyriders.new()
    self.Joyriders:register(self.RandomEvents, self.Inbox)
    self.FlyTipping = TheContractorFlyTipping.new()
    self.FlyTipping:register(self.RandomEvents, self.Inbox)
    -- 078: siphons the machines 069 could steal.
    self.DieselTheft = TheContractorDieselTheft.new()
    self.DieselTheft:register(self.RandomEvents, self.Inbox, self.Theft)
    -- 223: the guard dog's message.
    TCDoghouse.register(self.Inbox)
    self.GoodNews = TheContractorGoodNews.new()
    self.GoodNews:register(self.RandomEvents, self.Inbox)
    -- 074: after GoodNews, whose inbox kind its messages use.
    self.JobNews = TheContractorJobNews.new()
    self.JobNews:register(self.RandomEvents)
    self.RoadAccident = TheContractorRoadAccident.new()
    self.RoadAccident:register(self.RandomEvents, self.Inbox)
    -- 106: the load a tipped trailer spills, and the urgent job to clear it.
    self.CropSpill = TheContractorCropSpill.new()
    self.CropSpill:register(self.Inbox)
    -- 105: a hauler tips their trailer on the way back.
    self.TippedTrailer = TheContractorTippedTrailer.new()
    self.TippedTrailer:register(self.RandomEvents, self.Inbox)
    self.SprayDrift = TheContractorSprayDrift.new()
    self.SprayDrift:register(self.RandomEvents, self.Inbox)
    self.Poaching = TheContractorPoaching.new()
    self.Poaching:register(self.RandomEvents, self.Inbox)
    -- 104: a worker hurt at work, off sick through Staff.
    self.Injury = TheContractorInjury.new()
    self.Injury:register(self.RandomEvents, self.Inbox)
    -- 107: a tree down across a road after bad weather.
    self.FallenTree = TheContractorFallenTree.new()
    self.FallenTree:register(self.RandomEvents, self.Inbox)
    -- 222: the council's verge cutting, every May and October.
    self.RoadsideVerges = TheContractorRoadsideVerges.new()
    self.RoadsideVerges:register(self.Inbox)
    -- 278: the council's road salting, its offers and routes 222's.
    self.RoadSalting = TheContractorRoadSalting.new()
    self.RoadSalting:register(self.Inbox)
    -- 151: locals protesting on the roads by the farm for a day.
    self.Protest = TheContractorProtest.new()
    self.Protest:register(self.RandomEvents, self.Inbox)
    -- 100: customers' machines in repair zones (ADS).
    self.RepairContracts = TheContractorRepairContracts.new()
    self.RepairContracts:register(self.Inbox)
    -- 101: customers' machines broken down in the field (ADS), through 100.
    self.FieldBreakdowns = TheContractorFieldBreakdowns.new()
    self.FieldBreakdowns:register(self.RandomEvents)
    -- 108: the map's farm yards, for the farmers (109, 110).
    self.Yards = TheContractorYards.new()
    -- 110: the farmers and the local official, made from 109's split.
    self.Farmers = TheContractorFarmers.new()
    -- 113: each farm's relationship with each of them.
    self.Relationships = TheContractorRelationships.new()
    -- 130: talking to staff on their spots and farmers in their yards.
    self.YardTalk = TheContractorYardTalk.new()
    -- 129: complaints, and word getting round.
    self.Relationships:registerMessageKinds(self.Inbox)
    -- 225: goodwill with each farmer, and borrowing their machines.
    self.Goodwill = TheContractorGoodwill.new()
    self.Goodwill:registerMessageKinds(self.Inbox)
    -- 259: farmers' land leased by the farms.
    self.LandLeases = TheContractorLandLeases.new()
    self.LandLeases:registerMessageKinds(self.Inbox)
    -- 261: the farms' land let to farmers.
    self.LandLettings = TheContractorLandLettings.new()
    self.LandLettings:registerMessageKinds(self.Inbox)
    -- 265: fields that have changed since the map was made.
    self.Fields = TheContractorFields.new()
    -- 260: farmers offering the farms a field to lease.
    self.LandOffers = TheContractorLandOffers.new()
    self.LandOffers:register(self.RandomEvents, self.Inbox)
    -- 227: a farmer asking to borrow one of the farm's machines.
    self.LendRequests = TheContractorLendRequests.new()
    self.LendRequests:register(self.RandomEvents, self.Inbox)
    -- 204: an own-field job posted to the other companies.
    TCOwnJobPosting.registerMessageKinds(self.Inbox)
    -- 116: a farmer asking for a new part fitted to their own machine
    -- (ADS), through 100.
    self.FarmerFavours = TheContractorFarmerFavours.new()
    self.FarmerFavours:register(self.RandomEvents)
    -- 124: a farmer short of hay, straw or silage asks for the farm's bales, with
    -- their telehandler lent through 100's queue.
    self.YardBales = TheContractorYardBales.new()
    self.YardBales:register(self.RandomEvents, self.Inbox)
    -- 233: the farm's bale adverts, answered by 124's offers.
    self.BaleAdverts = TheContractorBaleAdverts.new()
    -- 236: a farmer's regular order for the farm's bales, each delivery 124's.
    self.BaleSupply = TheContractorBaleSupply.new()
    self.BaleSupply:register(self.Inbox)
    -- 279: farmers' spare bales, for the farm to buy and fetch.
    self.BaleSales = TheContractorBaleSales.new()
    self.BaleSales:register(self.Inbox)
    -- 126: a farmer with nobody to drive asks for their trailer load to be
    -- sold, the trailer lent through 100's queue.
    self.YardHaul = TheContractorYardHaul.new()
    self.YardHaul:register(self.RandomEvents, self.Inbox)
    -- 237: a farmer's pallets to sell.
    self.YardPallets = TheContractorYardPallets.new()
    self.YardPallets:register(self.RandomEvents, self.Inbox)
    -- 254: a farmer's animals to sell, their trailer to bring back.
    self.YardAnimals = TheContractorYardAnimals.new()
    self.YardAnimals:register(self.RandomEvents, self.Inbox)
    -- 271: a farmer's new machine to fetch from the shop.
    self.Transport = TheContractorTransport.new()
    self.Transport:register(self.RandomEvents, self.Inbox)
    -- 273: and their building materials (a transport job too).
    self.Materials = TheContractorMaterials.new()
    self.Materials:register(self.RandomEvents, self.Inbox)
    -- 230: grass silage into a farmer's bunker, and the bunkers fed out
    -- once they've fermented.
    self.Silage = TheContractorSilage.new()
    -- 127: a farmer's machine run dry on their field, brought out through
    -- 100's queue for the player to fill.
    self.EmergencyRefuel = TheContractorEmergencyRefuel.new()
    self.EmergencyRefuel:register(self.RandomEvents, self.Inbox)
    -- 128: land changing hands between farmers, and retirements.
    self.FarmerLandChanges = TheContractorFarmerLandChanges.new()
    self.FarmerLandChanges:register(self.RandomEvents, self.Inbox)
    -- 135: a machinery auction's site and lots (spike).
    self.AuctionSite = TheContractorAuctionSite.new()
    -- 136: its roadside signs (spike).
    self.AuctionSigns = TheContractorAuctionSigns.new()
    -- 163: the public days out, one at a time whatever the kind.
    self.PublicEvents = TheContractorPublicEvents.new()
    -- 137: the machinery auction, server-wide.
    self.Auctions = TheContractorAuctions.new()
    self.Auctions:register(self.Inbox)
    self.PublicEvents:registerKind(self.Auctions)
    -- 163: the open day, a day out with no lots (tcDebug only).
    self.OpenDay = TheContractorOpenDay.new()
    self.OpenDay:register(self.Inbox)
    self.PublicEvents:registerKind(self.OpenDay)
    -- 164: the show's site, a showground and ploughing plots (spike).
    self.ShowSite = TheContractorShowSite.new()
    -- 165: the agricultural show, once a year on 164's site.
    self.Show = TheContractorShow.new()
    self.Show:register(self.Inbox)
    self.PublicEvents:registerKind(self.Show)
    -- 167: its livestock classes, a competition on the day.
    self.ShowLivestock = TheContractorShowLivestock.new()
    self.ShowLivestock:register(self.Show)
    -- 169: its ploughing match, after the livestock.
    self.PloughingMatch = TheContractorPloughingMatch.new()
    self.PloughingMatch:register(self.Show)
    -- 170: a worker entered in the ploughing match.
    self.ShowWorker = TheContractorShowWorker.new()
    self.ShowWorker:register(self.Show)
    -- 171: the stalls and farmers at the show.
    self.ShowStands = TheContractorShowStands.new()
    self.ShowStands:register(self.Show)
    -- 172: the staff's day off for the show.
    self.ShowDayOff = TheContractorShowDayOff.new()
    self.ShowDayOff:register(self.Show, self.Inbox)
    -- 173: the breeders' pen (RealisticLivestock only), after the stands
    -- and the plots, whose farmers it keeps its breeder from.
    self.BreedersPen = TheContractorBreedersPen.new()
    self.BreedersPen:register(self.Show)
    -- 194: the dealers' stands, after the ploughing match, whose sponsor
    -- has the first.
    self.ShowDealers = TheContractorShowDealers.new()
    self.ShowDealers:register(self.Show)
    -- 205: the ball-throwing stall, its leaderboard a competition (last,
    -- so its prize comes after the show's own classes).
    self.ShowThrow = TheContractorShowThrow.new()
    self.ShowThrow:register(self.Show)
    -- 139: bids and the sale.
    self.AuctionSale = TheContractorAuctionSale.new()
    self.AuctionSale:register(self.Inbox)
    -- 152: farmers asking for auction lots to be inspected (ADS only).
    TCLotInspections.register(self.Inbox)
    self.InboxHUD = TCInboxHUD.new()
    -- 220: passenger seats set up per vehicle model.
    self.SeatSetup = TheContractorSeatSetup.new()
    -- 244: an imported company's machines on their way in.
    -- 250: a farmer out working their own field.
    self.FarmersAtWork = TheContractorFarmersAtWork.new()
    self.PendingImports = TheContractorPendingImports.new()
    self.PendingImports:register(self.Inbox)

    -- Module-level caches outlive a savegame; start each load clean.
    TCFieldAccess.reset()
    TCSoilFertilizer.reset()
    TCJobFieldMask.reset()
    TCEquipmentVisibility.reset()
    TCVehicleLock.reset()
    TCHaulage.reset()
    TCOwnFieldJobs.reset()
    TCFieldPreparation.reset()
    TCJobSupplies.reset()
    TCIdleStaff.reset()
    TCYardFarmers.reset()
    TCObserverSeats.reset()
    TCObserverEdge.reset()
    TCRideAlong.reset()
    TCPassengerSeats.reset()
    TCSeatEditor.reset()
    TheContractorYardHerds.reset()
    TCJobHotspots.reset()
    TCJobTag.reset()
    TCYardLabels.reset()
    TCVergeGuide.reset()
    TCZoneOutlines.reset()
    TCJobHud.reset()
    TheContractorRepairContracts.clearCache()
    TheContractorFarmerFleet.clearCatalog()

    -- 064: which parts of FS25_AdvancedDamageSystem's stock the Supplies
    -- tab can show (none without the mod).
    TCADSStock.detect()
    -- 090: whether ADS's own workshop can take our office staff.
    TCADSWorkshop.detect()
    -- 100: whether ADS can prepare customers' machines for repair zones.
    TCADSRepairContracts.detect()
    -- 135: whether ADS can give auction lots a history; 152: lots are for
    -- sale to ADS, so any farm may inspect one.
    TCADSUsedLots.detect()
    -- 166: what of FS25_RealisticLivestock the show's judge can read.
    TCRealisticLivestock.detect()
    -- 100/101: service vehicle mods' workshops list customers' machines.
    TCServiceVehicleMods.install()

    TheContractorDisableVanillaContracts.hideContractsTab()

    -- 062: parking slots only show in the construction menu.
    TCParking.installConstructionScreenHook()
    TCConstructionOrder.install()

    -- 037: staff-driver hooks - vanilla AI Helper starts always, plus
    -- AutoDrive/Courseplay for whichever of the two is loaded.
    TheContractorDrivers.installHooks()

    -- Precision Farming treats a job's field as a contract's.
    TCPrecisionFarming.install()
    -- 207: and Soil & Fertilizer's sprayer controls stand down on one.
    TCSoilFertilizer.install()
    -- FS25_MoistureSystem doesn't rot a live job's bales.
    TCMoistureSystem.install()

    g_gui:loadProfiles(TheContractor.dir .. "src/gui/guiProfiles.xml")
    -- The help pages' icons (modDesc's helpLines, tcHelpIcons.<page>).
    -- g_overlayManager outlives a savegame, so a second load in the same
    -- session finds them there already (and vanilla would warn).
    if g_overlayManager.textureConfigs == nil or g_overlayManager.textureConfigs.tcHelpIcons == nil then
        g_overlayManager:addTextureConfigFile(TheContractor.dir .. "xml/helpIcons.xml", "tcHelpIcons")
        -- Vanilla joins the config's <filename> (../images/helpIcons.dds)
        -- onto the config's folder as it stands, so put the plain path in.
        local config = g_overlayManager.textureConfigs ~= nil and g_overlayManager.textureConfigs.tcHelpIcons or nil
        if config ~= nil then
            local imageFilename = TheContractor.dir .. "images/helpIcons.dds"
            config.imageFilename = imageFilename
            for _, slice in pairs(config.slices or {}) do
                slice.filename = imageFilename
            end
        end
    end
    TCAdvertisingDialog.register()
    TCBaleAdvertDialog.register()
    TCBaleSupplyDialog.register()
    TCBuyBalesDialog.register()
    -- 259: leasing a farmer's land, and what can be done with a lease.
    TCLeaseDialog.register()
    TCManageLeaseDialog.register()
    -- 261: letting the farm's own land, and what can be done with it then.
    TCLetDialog.register()
    TCManageLettingDialog.register()
    TCDriverPickerDialog.register()
    TCEditPersonDialog.register()
    -- 240: creating the company, with a guide to the mod.
    TCCreateCompanyDialog.register()
    -- 282: its name and the job types it takes.
    TCConfigureCompanyDialog.register()
    -- 245: or bringing one from another save.
    TCImportCompanyDialog.register()
    -- 086: parking slot filters, set from a prompt standing in the slot.
    TCParkingSlotDialog.register()
    -- 267: which machines Park all takes, from the Logbook.
    TCParkingDialog.register()
    -- 093: the Jobs tab's Job details.
    TCJobDetailsDialog.register()
    -- 102: pricing an inspected ADS repair contract.
    TCQuoteDialog.register()
    -- 138: an auction lot's card.
    TCAuctionLotDialog.register()
    -- 228: a farmer's fleet.
    TCFarmerFleetDialog.register()
    -- 167: the show's entry form.
    TCShowEntryDialog.register()
    -- tcDebug dev: the testing dialog (jobs, the hitch test).
    TCDevDialog.register()
    -- tcDebug faceAges: a minimum age for each face.
    TCFaceAgeDialog.register()
    -- 130: talking to staff and farmers (R); setting up spots, parking
    -- slots and repair zones is TCCustomizePrompt's own key (Shift+R).
    TCYardTalkWorld.install()
    -- 155: wet weather sends people standing about indoors.
    TCShelter.install()
    -- 105: pushing a tipped trailer back onto its wheels.
    TCTippedTrailerActivatable.install()
    -- 138: viewing an auction lot.
    TCAuctionLotActivatable.install()
    -- 169: taking a ploughing plot at its start peg.
    TCPloughPlotActivatable.install()
    TCShowStandsWorld.install()
    -- 077: a worker's look is edited in the vanilla wardrobe.
    TCWardrobe.install()

    local menuContractor = MenuContractor.new(g_i18n)
    g_gui:loadGui(TheContractor.dir .. "src/gui/MenuContractor.xml", "menuContractor", menuContractor, true)

    MenuContractor.registerInIngameMenu(menuContractor, "pageContractor", { 0, 0, 128, 128 }, { 128, 128 },
        self:makeIsContractorMenuEnabledPredicate(), "pageSettings")
    menuContractor:initialize()

    self.MenuContractor = menuContractor

    -- 160/161: booked days follow the calendar. Before the load, which
    -- reads the calendar they were booked under.
    TCCalendarChange.install()
    -- Past days are dated as they fell, across a change of days per month.
    TCCalendarHistory.install()

    self:loadFromXMLFile()

    -- 090: after loading, so ADS's first read of our staff has them.
    TCADSWorkshop.register()

    -- 048: after loading, so the controls start on the saved values.
    TCSettingsMenu.inject()

    -- Tops the shared staff pool up if it's empty (fresh save, or an
    -- existing save from before the pool existed) — see
    -- TheContractorStaff:ensureInitialPool.
    self.Staff:ensureInitialPool()
    -- 201: and the agency's books.
    self.Agency:ensureInitialPool()

    self.JobGeneration:startHourlyTick()
    -- 250: after the job offers, which get first pick of the hour's fields.
    self.FarmersAtWork:startTicks()
    self.Advertising:startDailyTick()
    self.BaleAdverts:startDailyTick()
    self.BaleSupply:startDailyTick()
    self.RoadsideVerges:startDailyTick()
    self.RoadSalting:startHourlyTick()
    self.Jobs:startDailyTick()
    self.Staff:startDailyTick()
    self.Dispatch:startListening()
    self.Notices:startPeriodTick()
    self.Finances:startDailyTick()
    self.Inbox:startDailyTick()
    self.Overheads:startTicks()
    self.Claims:startDailyTick()
    -- 060: every machine prunes its own copy.
    self.Logbook:startDailyTick()
    self.RandomEvents:startDailyTick()
    self.RepairContracts:startDailyTick()
    -- 110: land changing hands (server).
    self.Farmers:startListening()
    -- 154: a farmer's yard spots go when a player buys the land (server).
    TCFarmerYardSpots.startListening()
    -- 137: the auction's schedule and days (server).
    self.Auctions:startListening()
    self.OpenDay:startListening()
    self.Show:startListening()
    self.AuctionSale:startListening()
    -- 113: relationships drift back towards neutral (server).
    self.Relationships:startPeriodTick()
    -- 225: goodwill each month, loans each day (server).
    self.Goodwill:startListening()
    -- 259: rent each month (server).
    self.LandLeases:startListening()
    self.LandLettings:startListening()

    -- Console commands: each subsystem registers its own (see TCConsole).
    TCConsole.reset()
    TheContractorStaff.registerConsoleCommands()
    TheContractorSeatSetup.registerConsoleCommands()
    TheContractorHolidays.registerConsoleCommands()
    TheContractorTraining.registerConsoleCommands()
    TheContractorMorale.registerConsoleCommands()
    TheContractorPayReviews.registerConsoleCommands()
    TheContractorStrikes.registerConsoleCommands()
    TheContractorAgency.registerConsoleCommands()
    TheContractorOffice.registerConsoleCommands()
    TheContractorWorkshop.registerConsoleCommands()
    TheContractorWorkingHours.registerConsoleCommands()
    TheContractorBreaks.registerConsoleCommands()
    TheContractorJobGeneration.registerConsoleCommands()
    TheContractorJobs.registerConsoleCommands()
    TheContractorObservers.registerConsoleCommands()
    TCOwnFieldJobs.registerConsoleCommands()
    TCOwnJobPosting.registerConsoleCommands()
    TheContractorFinances.registerConsoleCommands()
    TheContractorClaims.registerConsoleCommands()
    TheContractorReputation.registerConsoleCommands()
    TheContractorNotices.registerConsoleCommands()
    TheContractorLogbook.registerConsoleCommands()
    TheContractorParking.registerConsoleCommands()
    TheContractorRandomEvents.registerConsoleCommands()
    TheContractorMachineryInsurance.registerConsoleCommands()
    TCDoghouse.registerConsoleCommands()
    TheContractorYardHerds.registerConsoleCommands()
    TCSupplyStock.registerConsoleCommands()
    TCIdleStaff.registerConsoleCommands()
    TCDebris.registerConsoleCommands()
    TCAuctionCrowd.registerConsoleCommands()
    TCCrowdSound.registerConsoleCommands()
    TheContractorProtest.registerConsoleCommands()
    TheContractorAuctionSite.registerConsoleCommands()
    TheContractorAuctionSigns.registerConsoleCommands()
    TheContractorAuctions.registerConsoleCommands()
    TheContractorOpenDay.registerConsoleCommands()
    TheContractorShowSite.registerConsoleCommands()
    TheContractorShow.registerConsoleCommands()
    TheContractorShowLivestock.registerConsoleCommands()
    TheContractorPloughingMatch.registerConsoleCommands()
    TheContractorShowWorker.registerConsoleCommands()
    TheContractorShowStands.registerConsoleCommands()
    TheContractorShowDayOff.registerConsoleCommands()
    TheContractorBreedersPen.registerConsoleCommands()
    TheContractorShowDealers.registerConsoleCommands()
    TheContractorShowThrow.registerConsoleCommands()
    TCShowAnimals.registerConsoleCommands()
    -- 168: the ploughing match's scoring spike.
    TCPloughTrial.registerConsoleCommands()
    TCLotInspections.registerConsoleCommands()
    TheContractorRepairContracts.registerConsoleCommands()
    TheContractorYards.registerConsoleCommands()
    -- 110: tcFarmer list, with 109's preview.
    TheContractorFarmers.registerConsoleCommands()
    TheContractorFarmersAtWork.registerConsoleCommands()
    TheContractorRelationships.registerConsoleCommands()
    TheContractorGoodwill.registerConsoleCommands()
    TheContractorLandLeases.registerConsoleCommands()
    TheContractorLandLettings.registerConsoleCommands()
    TheContractorBaleSupply.registerConsoleCommands()
    TheContractorBaleSales.registerConsoleCommands()
    TheContractorYardTalk.registerConsoleCommands()
    PlaceableTCLogoSign.registerConsoleCommands()
    TCDevDialog.registerConsoleCommands()
    TCFaceAgeDialog.registerConsoleCommands()
    TCJobReport.registerConsoleCommands()
    TCVergeScan.registerConsoleCommands()
    TCFieldScanDebug.registerConsoleCommands()
    TCFieldCourseDebug.registerConsoleCommands()
    TCBalerAI.registerConsoleCommands()
    TheContractorRoadsideVerges.registerConsoleCommands()
    TheContractorRoadSalting.registerConsoleCommands()
    TheContractorSilage.registerConsoleCommands()
    TCSaveReader.registerConsoleCommands()
    TCModLoader.registerConsoleCommands()
    TCCompanyImport.registerConsoleCommands()
    TCConsole.install()

    -- A farm deleted in multiplayer takes its company with it (server).
    TCFarmDeletion.install()
    -- 204: posted jobs' offers lapse (server).
    TCOwnJobPosting.install()
    -- A vehicle reset or reconfigured keeps its jobs, logbook and the rest (server).
    TCVehicleReplace.install()

    TCLog.info("TheContractor: loadMap")
end

-- Called as a normal method (self == TheContractor) from loadMap, once the
-- savegame directory is known.
function TheContractor:loadFromXMLFile()
    if not g_currentMission:getIsServer() then return end

    local savegameFolderPath = g_currentMission.missionInfo.savegameDirectory
    if savegameFolderPath == nil then
        savegameFolderPath = ('%ssavegame%d'):format(getUserProfileAppPath(),
            g_currentMission.missionInfo.savegameIndex)
    end
    savegameFolderPath = savegameFolderPath .. "/"

    local filePath = savegameFolderPath .. TheContractor.SaveKey .. ".xml"
    if not fileExists(filePath) then
        return
    end

    local xmlFile = loadXMLFile(TheContractor.SaveKey, filePath)

    self.Settings:loadFromXMLFile(xmlFile)
    self.Fields:loadFromXMLFile(xmlFile)
    self.Reputation:loadFromXMLFile(xmlFile)
    -- Before Staff/Drivers: loading can retire a worker (039), which takes
    -- their notice down.
    self.Notices:loadFromXMLFile(xmlFile)
    self.Jobs:loadFromXMLFile(xmlFile)
    self.Staff:loadFromXMLFile(xmlFile)
    self.Cooldown:loadFromXMLFile(xmlFile)
    self.Company:loadFromXMLFile(xmlFile)
    self.Advertising:loadFromXMLFile(xmlFile)
    self.BaleAdverts:loadFromXMLFile(xmlFile)
    self.BaleSupply:loadFromXMLFile(xmlFile)
    self.BaleSales:loadFromXMLFile(xmlFile)
    self.RoadsideVerges:loadFromXMLFile(xmlFile)
    self.RoadSalting:loadFromXMLFile(xmlFile)
    self.Silage:loadFromXMLFile(xmlFile)
    self.Drivers:loadFromXMLFile(xmlFile)
    -- After Notices, so it can drop notice ids no longer on the board.
    self.Holidays:loadFromXMLFile(xmlFile)
    self.Finances:loadFromXMLFile(xmlFile)
    self.Inbox:loadFromXMLFile(xmlFile)
    self.Overheads:loadFromXMLFile(xmlFile)
    self.Claims:loadFromXMLFile(xmlFile)
    self.Association:loadFromXMLFile(xmlFile)
    self.HealthSafety:loadFromXMLFile(xmlFile)
    self.Training:loadFromXMLFile(xmlFile)
    self.Morale:loadFromXMLFile(xmlFile)
    self.PayReviews:loadFromXMLFile(xmlFile)
    self.Strikes:loadFromXMLFile(xmlFile)
    self.Agency:loadFromXMLFile(xmlFile)
    -- 090: after Staff, whose worker id counter it takes ids from.
    self.Office:loadFromXMLFile(xmlFile)
    self.Logbook:loadFromXMLFile(xmlFile)
    self.Parking:loadFromXMLFile(xmlFile)
    self.RandomEvents:loadFromXMLFile(xmlFile)
    self.MachineryInsurance:loadFromXMLFile(xmlFile)
    self.GoodNews:loadFromXMLFile(xmlFile)
    self.RepairContracts:loadFromXMLFile(xmlFile)
    self.Yards:loadFromXMLFile(xmlFile)
    self.Farmers:loadFromXMLFile(xmlFile)
    self.YardAnimals:loadFromXMLFile(xmlFile)
    self.Transport:loadFromXMLFile(xmlFile)
    self.Relationships:loadFromXMLFile(xmlFile)
    -- 225: after the relationships, which an older save's goodwill is seeded from.
    self.Goodwill:loadFromXMLFile(xmlFile)
    self.Goodwill:seedFromRelationships()
    self.LandLeases:loadFromXMLFile(xmlFile)
    self.LandLettings:loadFromXMLFile(xmlFile)
    self.YardTalk:loadFromXMLFile(xmlFile)
    self.FarmerLandChanges:loadFromXMLFile(xmlFile)
    self.AuctionSite:loadFromXMLFile(xmlFile)
    self.AuctionSigns:loadFromXMLFile(xmlFile)
    self.Auctions:loadFromXMLFile(xmlFile)
    self.OpenDay:loadFromXMLFile(xmlFile)
    self.ShowSite:loadFromXMLFile(xmlFile)
    self.Show:loadFromXMLFile(xmlFile)
    self.ShowLivestock:loadFromXMLFile(xmlFile)
    self.PloughingMatch:loadFromXMLFile(xmlFile)
    self.ShowWorker:loadFromXMLFile(xmlFile)
    self.ShowStands:loadFromXMLFile(xmlFile)
    self.ShowDayOff:loadFromXMLFile(xmlFile)
    self.BreedersPen:loadFromXMLFile(xmlFile)
    self.ShowDealers:loadFromXMLFile(xmlFile)
    self.ShowThrow:loadFromXMLFile(xmlFile)
    self.AuctionSale:loadFromXMLFile(xmlFile)
    self.SeatSetup:loadFromXMLFile(xmlFile)
    self.PendingImports:loadFromXMLFile(xmlFile)
    self.FarmersAtWork:loadFromXMLFile(xmlFile)
    TCCalendarChange.loadFromXMLFile(xmlFile)
    TCCalendarHistory.loadFromXMLFile(xmlFile)

    delete(xmlFile)
end

-- Server, once: turns the vehicle uniqueIds the save stored back into
-- network object ids (see TCVehicleIds). Vehicles load after loadMap, so
-- this waits for whichever comes first of the first update, a client
-- joining (a paused dedicated server has no updates) or a save.
function TheContractor:resolveSavedVehicles()
    if self.hasResolvedSavedVehicles or not g_currentMission:getIsServer() then
        return
    end
    self.hasResolvedSavedVehicles = true

    -- 265: only if vanilla had no fields.xml to read (installHooks).
    self.Fields:applySaved()

    self.Jobs:resolveSavedVehicles()
    self.Cooldown:resolveSavedVehicles()
    self.Logbook:resolveSavedVehicles()
    self.Parking:resolveSavedVehicles()
    -- 086: the machines in parking slots' filters.
    TCParking.resolveSavedVehicles()
    self.Theft:resolveSavedVehicles()
    -- 227: a machine lent to a farmer.
    self.LendRequests:resolveSavedVehicles()
    self.CourtesyVehicle:resolveSavedVehicles()
    self.RoadAccident:resolveSavedVehicles()
    self.TippedTrailer:resolveSavedVehicles()
    -- 100: after Jobs, whose workshop jobs it checks against ADS.
    self.RepairContracts:resolveSavedVehicles()
    -- 124: after RepairContracts, whose queue it sends a farmer's kit through.
    self.YardBales:resolveSavedVehicles()
    -- 126: likewise, a farmer's trailer.
    self.YardHaul:resolveSavedVehicles()
    self.YardPallets:resolveSavedVehicles()
    self.YardAnimals:resolveSavedVehicles()
    self.Transport:resolveSavedVehicles()
    -- 225: likewise, a borrowed machine.
    self.Goodwill:resolveSavedVehicles()
    -- 127: likewise, a farmer's machine run dry.
    self.EmergencyRefuel:resolveSavedVehicles()
    -- 135: an auction site's lots.
    self.AuctionSite:resolveSavedVehicles()
    -- 167: the show entries' husbandries.
    self.ShowLivestock:resolveSavedVehicles()
    -- 169: the ploughing match's kit (after the site's scene, loaded with the save).
    self.PloughingMatch:resolveSavedVehicles()
    -- 173: the breeder's trailers (after the show, which says whether it's still on).
    self.BreedersPen:resolveSavedVehicles()
    -- 194: the dealers' tractors (after the show, likewise).
    self.ShowDealers:resolveSavedVehicles()
    -- 244: after Parking, whose queue they join.
    self.PendingImports:resolveSavedVehicles()
    TCVehicleLock.repairSavedTabbable()
    -- 110: not vehicles, but the same moment: the map's fields, farmland
    -- owners and buildings are in place. After Jobs, whose customers it links.
    -- 114: the yards' standing spots, worked out on the server and synced.
    self.Yards:setUp()
    self.Farmers:setUp()
    -- 259: after Farmers, and the land.
    self.LandLeases:checkLoaded()
    self.LandLettings:checkLoaded()
    -- 214: after Farmers, whose customers and frugality an offer's numbers
    -- come from.
    self.Jobs:setUpSavedQuotes()
end

-- Appended onto FSBaseMission.saveSavegame (see installSaveHook below), so
-- this runs with `self` bound to the mission instance, not TheContractor —
-- go via g_currentMission.TheContractor instead, same as RedTape does.
function TheContractor:saveToXmlFile()
    if not g_currentMission:getIsServer() then return end

    local tc = g_currentMission.TheContractor
    if tc == nil then return end

    tc:resolveSavedVehicles()

    local savegameFolderPath = g_currentMission.missionInfo.savegameDirectory .. "/"

    local xmlFile = createXMLFile(TheContractor.SaveKey, savegameFolderPath .. TheContractor.SaveKey .. ".xml",
        TheContractor.SaveKey)

    tc.Settings:saveToXmlFile(xmlFile)
    tc.Fields:saveToXmlFile(xmlFile)
    tc.Reputation:saveToXmlFile(xmlFile)
    tc.Jobs:saveToXmlFile(xmlFile)
    tc.Staff:saveToXmlFile(xmlFile)
    tc.Cooldown:saveToXmlFile(xmlFile)
    tc.Company:saveToXmlFile(xmlFile)
    tc.Advertising:saveToXmlFile(xmlFile)
    tc.BaleAdverts:saveToXmlFile(xmlFile)
    tc.BaleSupply:saveToXmlFile(xmlFile)
    tc.BaleSales:saveToXmlFile(xmlFile)
    tc.RoadsideVerges:saveToXmlFile(xmlFile)
    tc.RoadSalting:saveToXmlFile(xmlFile)
    tc.Silage:saveToXmlFile(xmlFile)
    tc.Drivers:saveToXmlFile(xmlFile)
    tc.Notices:saveToXmlFile(xmlFile)
    tc.Holidays:saveToXmlFile(xmlFile)
    tc.Finances:saveToXmlFile(xmlFile)
    tc.Inbox:saveToXmlFile(xmlFile)
    tc.Overheads:saveToXmlFile(xmlFile)
    tc.Claims:saveToXmlFile(xmlFile)
    tc.Association:saveToXmlFile(xmlFile)
    tc.HealthSafety:saveToXmlFile(xmlFile)
    tc.Training:saveToXmlFile(xmlFile)
    tc.Morale:saveToXmlFile(xmlFile)
    tc.PayReviews:saveToXmlFile(xmlFile)
    tc.Strikes:saveToXmlFile(xmlFile)
    tc.Agency:saveToXmlFile(xmlFile)
    tc.Office:saveToXmlFile(xmlFile)
    tc.Logbook:saveToXmlFile(xmlFile)
    tc.Parking:saveToXmlFile(xmlFile)
    tc.RandomEvents:saveToXmlFile(xmlFile)
    tc.MachineryInsurance:saveToXmlFile(xmlFile)
    tc.GoodNews:saveToXmlFile(xmlFile)
    tc.RepairContracts:saveToXmlFile(xmlFile)
    tc.Yards:saveToXmlFile(xmlFile)
    tc.Farmers:saveToXmlFile(xmlFile)
    tc.YardAnimals:saveToXmlFile(xmlFile)
    tc.Transport:saveToXmlFile(xmlFile)
    tc.Relationships:saveToXmlFile(xmlFile)
    tc.Goodwill:saveToXmlFile(xmlFile)
    tc.LandLeases:saveToXmlFile(xmlFile)
    tc.LandLettings:saveToXmlFile(xmlFile)
    tc.YardTalk:saveToXmlFile(xmlFile)
    tc.FarmerLandChanges:saveToXmlFile(xmlFile)
    tc.AuctionSite:saveToXmlFile(xmlFile)
    tc.AuctionSigns:saveToXmlFile(xmlFile)
    tc.Auctions:saveToXmlFile(xmlFile)
    tc.OpenDay:saveToXmlFile(xmlFile)
    tc.ShowSite:saveToXmlFile(xmlFile)
    tc.Show:saveToXmlFile(xmlFile)
    tc.ShowLivestock:saveToXmlFile(xmlFile)
    tc.PloughingMatch:saveToXmlFile(xmlFile)
    tc.ShowWorker:saveToXmlFile(xmlFile)
    tc.ShowStands:saveToXmlFile(xmlFile)
    tc.ShowDayOff:saveToXmlFile(xmlFile)
    tc.BreedersPen:saveToXmlFile(xmlFile)
    tc.ShowDealers:saveToXmlFile(xmlFile)
    tc.ShowThrow:saveToXmlFile(xmlFile)
    tc.AuctionSale:saveToXmlFile(xmlFile)
    tc.SeatSetup:saveToXmlFile(xmlFile)
    tc.PendingImports:saveToXmlFile(xmlFile)
    tc.FarmersAtWork:saveToXmlFile(xmlFile)
    TCCalendarChange.saveToXmlFile(xmlFile)
    TCCalendarHistory.saveToXmlFile(xmlFile)

    saveXMLFile(xmlFile)
    delete(xmlFile)
    TCCompanyLogo.savePending()
end

-- Mission00.saveSavegame is inherited from FSBaseMission via metatable, so it is
-- ALWAYS non-nil even when Mission00 has no override of its own. Checking it directly
-- (without rawget) would make us always shadow Mission00, permanently orphaning any
-- mod that later hooks FSBaseMission.saveSavegame (the standard convention most mods
-- use, e.g. inside FSBaseMission.onStartMission). Only target Mission00 if another mod
-- has already put its own property there — otherwise stay on FSBaseMission so we remain
-- part of the shared chain. (Same reasoning as FS25_RedTape's installSaveHook.)
function TheContractor.installSaveHook()
    if TheContractor.saveHookInstalled then
        return
    end

    local target = FSBaseMission
    if Mission00 ~= nil and rawget(Mission00, "saveSavegame") ~= nil then
        target = Mission00
    end

    target.saveSavegame = Utils.appendedFunction(target.saveSavegame, TheContractor.saveToXmlFile)
    TheContractor.saveHookInstalled = true
end

function TheContractor:sendInitialClientState(connection, user, farm)
    -- self is the mission here (appended onto FSBaseMission).
    g_currentMission.TheContractor:resolveSavedVehicles()
    connection:sendEvent(TCInitialClientStateEvent.new())
end

function TheContractor.installInitialClientStateHook()
    if TheContractor.initialClientStateHookInstalled then
        return
    end

    FSBaseMission.sendInitialClientState = Utils.appendedFunction(FSBaseMission.sendInitialClientState,
        TheContractor.sendInitialClientState)
    TheContractor.initialClientStateHookInstalled = true
end

-- Appended onto FSBaseMission.onStartMission (self is the mission): runs
-- once every mod's loadMap is done, for anything that needs another mod's
-- additions in place (see Staff:restoreLooks).
function TheContractor:onStartMission()
    -- Over any other mod's patch of the same check (TCFieldAccess).
    TCFieldAccess.install()
    -- 155: the weather's ready by now.
    TCShelter.refresh()
    -- 185: no helper ever buys, whatever the save had set.
    TCNoHelperBuying.apply()
    -- 222: the verge lines over another mod's minimap drawFields.
    if g_currentMission.hud ~= nil then
        TCVergeMap.installInstanceHook(g_currentMission.hud.ingameMap)
    end

    local tc = g_currentMission.TheContractor
    if tc == nil then return end

    tc.Staff:restoreLooks()
end

function TheContractor.installStartMissionHook()
    if TheContractor.startMissionHookInstalled then
        return
    end

    FSBaseMission.onStartMission = Utils.appendedFunction(FSBaseMission.onStartMission,
        TheContractor.onStartMission)
    TheContractor.startMissionHookInstalled = true
end

function TheContractor:deleteMap()
    TCLog.info("TheContractor: deleteMap")

    TCWardrobe.endSession()
    TCYardTalkWorld.uninstall()
    TCCustomizePrompt.reset()
    TCSeatEditor.reset()
    TheContractorYardHerds.hideAll()
    TCShelter.uninstall()
    TCTippedTrailerActivatable.uninstall()
    TCAuctionLotActivatable.uninstall()
    TCPloughPlotActivatable.uninstall()
    TCPloughAI.reset()
    if self.FarmersAtWork ~= nil then
        self.FarmersAtWork:delete()
    end
    TCFarmerFieldAI.reset()
    TCShowStandsWorld.uninstall()
    TCADSUsedLots.uninstall()
    if self.PloughingMatch ~= nil then
        self.PloughingMatch:delete()
    end
    if self.BreedersPen ~= nil then
        self.BreedersPen:delete()
    end
    -- 205: a go's balls.
    if self.ShowThrow ~= nil then
        self.ShowThrow:delete()
    end

    if self.JobGeneration ~= nil then
        self.JobGeneration:stopHourlyTick()
    end

    if self.Advertising ~= nil then
        self.Advertising:stopDailyTick()
    end

    if self.BaleAdverts ~= nil then
        self.BaleAdverts:stopDailyTick()
    end

    if self.BaleSupply ~= nil then
        self.BaleSupply:stopDailyTick()
    end

    if self.RoadsideVerges ~= nil then
        self.RoadsideVerges:stopDailyTick()
    end

    if self.RoadSalting ~= nil then
        self.RoadSalting:stopHourlyTick()
    end

    if self.Jobs ~= nil then
        self.Jobs:stopDailyTick()
    end

    if self.Staff ~= nil then
        self.Staff:stopDailyTick()
    end

    if self.Dispatch ~= nil then
        self.Dispatch:stopListening()
    end

    if self.Notices ~= nil then
        self.Notices:stopPeriodTick()
    end

    if self.Finances ~= nil then
        self.Finances:stopDailyTick()
    end

    if self.Inbox ~= nil then
        self.Inbox:stopDailyTick()
    end

    if self.Overheads ~= nil then
        self.Overheads:stopTicks()
    end

    if self.Claims ~= nil then
        self.Claims:stopDailyTick()
    end

    if self.Logbook ~= nil then
        self.Logbook:stopDailyTick()
    end

    if self.RandomEvents ~= nil then
        self.RandomEvents:stopDailyTick()
    end

    if self.RepairContracts ~= nil then
        self.RepairContracts:stopDailyTick()
        self.RepairContracts:stopListening()
    end

    if self.Farmers ~= nil then
        self.Farmers:stopListening()
    end
    TCFarmerYardSpots.stopListening()

    if self.Relationships ~= nil then
        self.Relationships:stopPeriodTick()
    end
    if self.Goodwill ~= nil then
        self.Goodwill:stopListening()
    end
    if self.LandLeases ~= nil then
        self.LandLeases:stopListening()
    end
    if self.LandLettings ~= nil then
        self.LandLettings:stopListening()
    end

    if self.InboxHUD ~= nil then
        self.InboxHUD:delete()
    end

    -- 108: the yard markers, if shown.
    if self.Yards ~= nil then
        self.Yards:hideMarkers()
    end
    -- 109: the farmer split's markers, if shown.
    TheContractorFarmerSplit.hideMarkers()
    -- The farmers' yard markers, if shown.
    TheContractorFarmers.hideYardMarkers()
    -- 124: the drop areas' markings.
    if self.YardBales ~= nil then
        self.YardBales:delete()
    end
    -- 136: the auction signs' models and markers.
    if self.AuctionSigns ~= nil then
        self.AuctionSigns:delete()
    end
    -- 137: the auction's marker and crowd.
    if self.AuctionSale ~= nil then
        self.AuctionSale:stopListening()
    end
    if self.Auctions ~= nil then
        self.Auctions:stopListening()
        self.Auctions:delete()
    end
    if self.Show ~= nil then
        self.Show:stopListening()
        self.Show:delete()
    end
    if self.OpenDay ~= nil then
        self.OpenDay:stopListening()
        self.OpenDay:delete()
    end
    -- 126: trailer models read for this session.
    if TheContractorYardHaul ~= nil then
        TheContractorYardHaul.clearSpecCache()
    end
    if TheContractorYardPallets ~= nil then
        TheContractorYardPallets.clearSpecCache()
    end
    -- 127: tank sizes read for this session.
    if TheContractorEmergencyRefuel ~= nil then
        TheContractorEmergencyRefuel.clearTankCache()
    end

    -- 065: frees the standing workers' models.
    TCIdleStaff.reset()
    TCYardFarmers.reset()
    TCObserverSeats.reset()
    TCObserverEdge.reset()
    TCRideAlong.reset()
    TCPassengerSeats.reset()
    -- 088: the due jobs' map markers.
    TCJobHotspots.reset()
    TCJobTag.reset()
    TCYardLabels.reset()
    TCVergeGuide.reset()
    TCZoneOutlines.reset()
    TCFieldScanDebug.reset()
    TCFieldCourseDebug.reset()
    TCBalerAI.reset()
    if self.Fields ~= nil then
        self.Fields:delete()
    end
    -- Live jobs' fields on the mission map (it goes with the map).
    TCJobFieldMask.reset()
    -- Player-driven jobs' HUD progress bars.
    TCJobHud.reset()
    -- 134: an auction crowd goes with the map.
    TCAuctionCrowd.reset()
    -- 140: and the auction site's dressing.
    TCAuctionProps.reset()
    TCShowPenTrailers.reset()
    TCShowDisplayTrailer.reset()
    TCShowAnimalAnimation.reset()
    -- 151: a protest's people, placards, blocks and markers.
    TCProtestCrowd.reset()
    -- The crowd's noise (the site's and protests').
    TCCrowdSound.reset()
    -- 107: the traffic blocks on fallen trees' roads.
    TCFallenTreeBlocks.reset()

    TCConsole.uninstall()
    TCFarmDeletion.uninstall()
    TCOwnJobPosting.uninstall()
    TCVehicleReplace.uninstall()
    TCCalendarChange.uninstall()
    TCCalendarHistory.uninstall()

    if g_currentMission ~= nil and g_currentMission.TheContractor == self then
        g_currentMission.TheContractor = nil
    end
end

function TheContractor:update(dt)
    -- Before anything that touches job equipment.
    self:resolveSavedVehicles()

    if self.InboxHUD ~= nil then
        self.InboxHUD:update(dt)
    end

    TCJobProgress.update(dt)
    TCEquipmentVisibility.update(dt)
    TCFieldAccess.update(dt)
    TCSoilFertilizer.update(dt)
    -- Live jobs' fields on vanilla's mission map: no growth or tramlines.
    TCJobFieldMask.update(dt)
    TCVehicleLock.update(dt)
    TCHaulage.update(dt)
    TCFieldPreparation.update(dt)
    TCJobSupplies.update(dt)
    -- 147: bin bags squash on every machine that draws them.
    TCDebris.updateSquash(dt)
    -- 168: a ploughing trial's path (server).
    TCPloughTrial.update(dt)
    TCFieldScanDebug.update(dt)
    TCFieldCourseDebug.update()
    -- 265: a farmland's ground being read (server).
    if self.Fields ~= nil then
        self.Fields:update()
    end
    -- 239: farmers' yards' animals (this machine's), and the server's filling.
    TheContractorYardHerds.update(dt)
    -- 249: farmers' tractors follow a changed farming scale (server).
    TheContractorFarmerFleet.update(dt)

    if self.Dispatch ~= nil then
        self.Dispatch:update(dt)
    end

    if self.Watchdog ~= nil then
        self.Watchdog:update(dt)
    end

    if self.Jobs ~= nil then
        self.Jobs:update(dt)
    end
    -- 213: who's driving player-driven jobs (server).
    TCStaffDrivenJobs.update(dt)

    -- 160/161: the first update after a load checks the calendar (server),
    -- after Jobs has filled in an old save's missing deadlines.
    TCCalendarChange.update()
    TCCalendarHistory.update()

    if self.Cooldown ~= nil then
        self.Cooldown:update(dt)
    end

    if self.Parking ~= nil then
        self.Parking:update(dt)
    end

    -- 105: tipped trailers righted or gone (server).
    if self.TippedTrailer ~= nil then
        self.TippedTrailer:update(dt)
    end

    -- 075: fly-tipped pieces rolled off their pile put back (server).
    if self.FlyTipping ~= nil then
        self.FlyTipping:update(dt)
    end

    -- 107: fallen tree sites (every machine), cuts and clearing (server).
    if self.FallenTree ~= nil then
        self.FallenTree:update(dt)
    end
    -- 107: traffic blocks on fallen trees' roads (every machine).
    TCFallenTreeBlocks.update(dt)

    -- 151: protests going out and ending (server).
    if self.Protest ~= nil then
        self.Protest:update(dt)
    end

    -- 106: where spills can be cleared up (every machine).
    if self.CropSpill ~= nil then
        self.CropSpill:update(dt)
    end

    -- 100: customers' machines arriving and being collected (server).
    if self.RepairContracts ~= nil then
        self.RepairContracts:update(dt)
    end

    -- 124: bales delivered to farmers' drop areas and the kit going home
    -- (server), and the drop areas' markings (every machine).
    if self.YardBales ~= nil then
        self.YardBales:update(dt)
    end
    -- 279: bales bought from farmers, fetched, and each month's lots (server).
    if self.BaleSales ~= nil then
        self.BaleSales:update(dt)
    end
    -- 126: finished jobs' trailers going home (server).
    if self.YardHaul ~= nil then
        self.YardHaul:update(dt)
    end
    if self.YardPallets ~= nil then
        self.YardPallets:update(dt)
    end
    -- 254: animals sold at the dealer, trailers brought back (server), and
    -- none of them left in vanilla's animal menus (every machine).
    if self.YardAnimals ~= nil then
        self.YardAnimals:update(dt)
        TCAnimalDealers.update(dt)
    end
    -- 271: farmers' new machines out at the shop, and taken once they're
    -- delivered (server).
    if self.Transport ~= nil then
        self.Transport:update(dt)
    end
    -- 230: silage bunkers blanketed short, and fermented ones fed out (server).
    if self.Silage ~= nil then
        self.Silage:update(dt)
    end
    -- 225: borrowed machines collected, returned or fetched (server).
    if self.Goodwill ~= nil then
        self.Goodwill:update(dt)
    end
    -- 127: finished refuels' machines going home (server).
    if self.EmergencyRefuel ~= nil then
        self.EmergencyRefuel:update(dt)
    end
    -- 135: an auction site's spawning costs (server).
    if self.AuctionSite ~= nil and g_currentMission:getIsServer() then
        self.AuctionSite:update(dt)
    end
    -- 136: auction signs' models and markers, once they've changed (every
    -- machine).
    if self.AuctionSigns ~= nil then
        self.AuctionSigns:update(dt)
    end
    -- 137: the auction's marker and crowd, once it's changed (every
    -- machine).
    if self.Auctions ~= nil then
        self.Auctions:update(dt)
    end
    if self.Show ~= nil then
        self.Show:update(dt)
    end
    -- 182: the show's animals into their pens (server).
    if self.ShowLivestock ~= nil and g_currentMission:getIsServer() then
        self.ShowLivestock:update(dt)
    end
    -- 224: the breeders' trailers kept on their spots (server).
    if self.BreedersPen ~= nil and g_currentMission:getIsServer() then
        self.BreedersPen:update(dt)
    end
    -- 205: the ball-throwing stall's go and its farmers' and visitors'
    -- goes (server).
    if self.ShowThrow ~= nil and g_currentMission:getIsServer() then
        self.ShowThrow:update(dt)
    end
    -- The drop-off zone's parked trailer, following the scene (server).
    TCShowDisplayTrailer.update(dt)
    -- 169: the ploughing match's path, kit and painting (server), its
    -- markers and farmers (every machine).
    if self.PloughingMatch ~= nil then
        self.PloughingMatch:update(dt)
    end
    -- 250: a farmer at work on their field (server).
    if self.FarmersAtWork ~= nil then
        self.FarmersAtWork:update(dt)
    end
    if self.OpenDay ~= nil then
        self.OpenDay:update(dt)
    end

    if self.Drivers ~= nil then
        self.Drivers:update(dt)
    end

    -- 097: overtime (server).
    if self.WorkingHours ~= nil then
        self.WorkingHours:update(dt)
    end
    -- 131: breaks (server).
    if self.Breaks ~= nil then
        self.Breaks:update(dt)
    end

    -- After Drivers: its first update relinks saved bindings, which the
    -- logbook's driver sessions follow.
    if self.Logbook ~= nil then
        self.Logbook:update(dt)
    end

    -- 065: idle staff on standing spots (clients only).
    TCIdleStaff.update(dt)
    -- 114: farmers in their yards (clients only).
    TCYardFarmers.update(dt)
    -- 217: observers in the passenger seat (clients only).
    TCObserverSeats.update(dt)
    -- 218: observers who aren't seated, at the field's edge (clients only).
    TCObserverEdge.update(dt)
    -- 219: passenger seats on while someone rides along in a job's vehicle.
    TCRideAlong.update(dt)
    -- 220: every vehicle of a model given its passenger seat set-up
    -- (every machine).
    TCPassengerSeats.update(dt)
    -- 171: the show's stallholders and farmers, and talking to them.
    if g_currentMission:getIsClient() then
        TCShowStandsWorld.update(dt)
        -- 130: what Shift+R sets up here.
        TCCustomizePrompt.update(dt)
        -- 220: what Right Shift + P sets up here, and its panel.
        TCSeatEditor.update(dt)
        -- 182: a penned animal hidden in its trailer.
        TCShowPenTrailers.update(dt)
    end
    -- 134: an auction crowd, if one's up (clients only).
    TCAuctionCrowd.update(dt)
    -- 140: the auction site's props, following its scene
    -- (every machine; a server without a client loads only what collides).
    TCAuctionProps.update(dt)
    -- 151: a protest's people and placards (clients), blocks (every
    -- machine) and markers (its farm's players).
    TCProtestCrowd.update(dt)
    -- The crowd's noise round the site and protests (clients only).
    TCCrowdSound.update(dt)

    -- 088: map markers on the fields of jobs due this month.
    TCJobHotspots.update(dt)
    -- 247: the tagged job place, kept up with the job.
    TCJobTag.update(dt)
    -- 222: the verge section to cut nearest the player, to draw.
    TCVergeGuide.update(dt)
    -- 257: the parking slots', zones' and spots' outlines.
    TCZoneOutlines.update(dt)
    -- Progress bars for jobs allocated to a player.
    TCJobHud.update(dt)
end

-- 220: the passenger seat set-up panel's buttons take the mouse while it's open.
function TheContractor:mouseEvent(posX, posY, isDown, isUp, button)
    TCSeatEditor.mouseEvent(posX, posY, isDown, isUp, button)
end

function TheContractor:draw()
    if self.InboxHUD ~= nil then
        self.InboxHUD:draw()
    end
    -- 220: the passenger seat set-up panel.
    TCSeatEditor.draw()
    -- 135: an auction site's layout, as debug lines (the server's own).
    if self.AuctionSite ~= nil then
        self.AuctionSite:draw()
    end
    -- 164: the show site's plan, while the console's drawing it.
    if self.ShowSite ~= nil then
        self.ShowSite:draw()
    end
    -- 151: tcDebug protestShow's block outlines.
    TCProtestCrowd.draw()
    -- 222: that verge section, on the ground.
    TCVergeGuide.draw()
    -- 168: a ploughing trial's plot and path.
    TCPloughTrial.draw()
    TCFieldScanDebug.draw()
end

-- After every event file: TC_DATA_UPDATED for each of ours.
TCDataUpdated.install()
TheContractor.installSaveHook()
TheContractor.installInitialClientStateHook()
TheContractor.installStartMissionHook()
TheContractorFields.installHooks()
TCYardLabels.installHooks()

addModEventListener(TheContractor)
