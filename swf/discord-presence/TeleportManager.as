package com.disney.fairies.managers
{
   import com.disney.fairies.AppController;
   import com.disney.fairies.FairiesConstants;
   import com.disney.fairies.MMOConstants;
   import com.disney.fairies.distributed.CentralLogger;
   import com.disney.fairies.distributed.DistributedFairyBase;
   import com.disney.fairies.distributed.DistributedFairyGM;
   import com.disney.fairies.distributed.DistributedFairyPlayer;
   import com.disney.fairies.distributed.DistributedMeadow;
   import com.disney.fairies.distributed.FairiesHomeRealm;
   import com.disney.fairies.distributed.RealmGuardian;
   import com.disney.fairies.events.*;
   import com.disney.fairies.fsm.FiniteStateMachine;
   import com.disney.fairies.gateways.validators.BaseGatewayEntryValidator;
   import com.disney.fairies.generated.iremote.IRDistributedFairyPlayer;
   import com.disney.fairies.media.WebappRequest;
   import com.disney.fairies.teleport.ChannelChanger;
   import com.disney.fairies.teleport.TeleportTarget;
   import com.disney.fairies.util.Util;
   import com.disney.log.Logger;
   import com.disney.net.otp.managers.NetworkManager;
   import flash.events.Event;
   import flash.events.EventDispatcher;
   import flash.external.ExternalInterface;
   
   public class TeleportManager extends EventDispatcher
   {
      
      private static var _instance:TeleportManager;
      
      private static var log:Logger = Logger.getLogger(TeleportManager);
      
      private static const HISTORY_LENGTH:int = 10;
      
      public static const HOME_ZONE_AVAILABLE:int = 0;
      
      public static const HOME_ZONE_UNAVAILABLE:int = 1;
      
      public static const HOME_ZONE_POPULATION_LOCKED:int = 2;
      
      private static const TIMEOUT_LIMIT:int = 3;
      
      public static const REQUEST_TELEPORT:String = "requestTeleport";
      
      public static const ON_TELEPORT_FAILED:String = "onTeleportFailed";
      
      public static const ON_DISTIRICTS_LOADED:String = "onRealmsLoaded";
      
      public static const ON_TELEPORT_COMPLETE:String = "onTeleportComplete";
      
      public static const DC_LIBS_LOADED:String = "onDCLibsLoaded";
      
      public static const TELEPORT_IN:String = "teleportIn";
      
      public static const TELEPORT_OUT:String = "teleportOut";
      
      public static const LOAD_ZONE_DATA:String = "loadZoneData";
      
      public static const POST_TELEPORT_LOAD:String = "postTeleportLoad";
      
      public static const TELEPORT_FLY_TO_FAIRY_SAME_MEADOW:String = "teleportShortCircuit";
      
      public static const DEFAULT_LOCATION:String = "default";
      
      public static const POLL_FOR_BLOCKERS:String = "pollForBlockers";
      
      public static const TELEPORT_QUEUE_CLEARED:String = "targetQueueCleared";
      
      private var _fsm:FiniteStateMachine;
      
      private var _pendingTarget:TeleportTarget;
      
      private var _timeoutCount:int = 0;
      
      private var _failEvent:TeleportFailedEvent;
      
      public var homeTypeOverride:int = 0;
      
      private var _preferredRealmId:uint;
      
      private var _numOfInterestsRecieved:int;
      
      private var _allowedStartMeadows:Array;
      
      private var _targetCandidate:TeleportTarget;
      
      private var _queuedTarget:TeleportTarget;
      
      private var _targetHistory:Array;
      
      private var _pendingDecorationID:int;
      
      private var _mostRecentTarget:TeleportTarget;
      
      private var _loadCount:int = 0;
      
      private var _channelChanger:ChannelChanger;
      
      private var _targetToAddAfterInterest:TeleportTarget;
      
      private var _requested:TeleportTarget;
      
      public var gardenTypeOverride:int = 0;
      
      public function TeleportManager()
      {
         super();
         if(Boolean(_instance))
         {
            throw new Error("TeleportManager is a singleton and can only be accessed through TeleportManager.getInstance()");
         }
         _instance = this;
         this._fsm = new FiniteStateMachine("TeleportMachine",this.idle);
         this._fsm[this.fresh] = {
            "id":"Fresh",
            "init":this.idle,
            "beforeExit":this.exitFresh
         };
         this._fsm[this.idle] = {
            "id":"Idle",
            "getRealms":this.loadRealms,
            "wait":this.waitForResponse,
            "teleport":this.teleportOut,
            "halting":this.halted,
            "afterExit":this.afterIdle
         };
         this._fsm[this.halted] = {
            "id":"Halted",
            "resume":this.idle
         };
         this._fsm[this.loadRealms] = {
            "id":"LoadRealms",
            "success":this.idle,
            "disconnect":this.idle
         };
         this._fsm[this.failAndReset] = {
            "id":"FailAndReset",
            "success":this.idle,
            "disconnect":this.idle
         };
         this._fsm[this.waitForResponse] = {
            "id":"WaitForResponse",
            "teleport":this.teleportOut,
            "timeout":this.failAndReset,
            "rejected":this.failAndReset,
            "disconnect":this.idle
         };
         this._fsm[this.teleportOut] = {
            "id":"TeleportOut",
            "success":this.loadZoneData,
            "timeout":this.teleportOutTimeOut,
            "disconnect":this.idle
         };
         this._fsm[this.teleportOutTimeOut] = {
            "id":"TeleportOutTimeOut",
            "success":this.teleportOut,
            "disconnect":this.idle
         };
         this._fsm[this.loadZoneData] = {
            "id":"LoadZoneData",
            "success":this.teleportIn,
            "disconnect":this.idle
         };
         this._fsm[this.loadZoneDataTimeOut] = {
            "id":"LoadZoneDataTimeOut",
            "success":this.teleportIn,
            "fail":this.failAndReset,
            "disconnect":this.idle
         };
         this._fsm[this.teleportIn] = {
            "id":"TeleportIn",
            "success":this.postTeleportLoad,
            "disconnect":this.idle
         };
         this._fsm[this.postTeleportLoad] = {
            "id":"PostTeleportLoad",
            "success":this.teleportComplete,
            "disconnect":this.idle
         };
         this._fsm[this.teleportComplete] = {
            "id":"TeleportComplete",
            "success":this.idle,
            "disconnect":this.idle
         };
         this._fsm.start(this.fresh);
         DCWorldManager.getInstance().world.addEventListener(NetworkManager.DISCONNECTED,this.onDCWorldDisconnect);
      }
      
      public static function getInstance() : TeleportManager
      {
         if(_instance == null)
         {
            _instance = new TeleportManager();
         }
         return _instance;
      }
      
      public function validateZoneEntryForLocalFairy(param1:uint, param2:Function) : void
      {
         var _loc3_:Class = null;
         var _loc4_:BaseGatewayEntryValidator = null;
         log.debug("targetZoneVelvetRopedForLocalFairy - zone to check : " + param1.toString());
         if(!DistributedFairyPlayer.localPlayerFairy.hasBeenBootedFromZone(param1))
         {
            if(this._targetCandidate.isHome)
            {
               _loc3_ = BaseGatewayEntryValidator.getGatewayEntryValidatorByName("HomeValidator");
            }
            else
            {
               _loc3_ = BaseGatewayEntryValidator.getGatewayEntryValidatorForZone(param1);
            }
            if(_loc3_ != null)
            {
               _loc4_ = new _loc3_();
               _loc4_[BaseGatewayEntryValidator.VALIDATOR_METHOD](DistributedFairyPlayer.localPlayerFairy,null,param2,this._targetCandidate.isHome,this._targetCandidate.isHome ? param1 : null);
            }
            else
            {
               param2(!(DistributedFairyPlayer.localPlayerFairy.velvetRope < 0 && MMOConstants.PERMENANTLY_VELVET_ROPED_ZONES.indexOf(param1,0) > -1));
            }
         }
         else
         {
            param2(false);
         }
      }
      
      public function get adventureIndexConfig() : XML
      {
         return ConfigManager.getInstance().getTable("adventureIndex");
      }
      
      public function get lastTeleportFailed() : Boolean
      {
         return this._failEvent != null;
      }
      
      public function getMeadowName(param1:int, param2:Boolean = false) : String
      {
         var _loc3_:String = null;
         var _loc4_:TeleportTarget = null;
         _loc4_ = new TeleportTarget(MMOConstants.TELEPORT_MODE_LOCATION,param1);
         switch(_loc4_.zoneType)
         {
            case MMOConstants.ZONE_TYPE_GAME:
               if(param2)
               {
                  _loc3_ = this.zoneAssetConfig.child("copy")[0]["gameName" + param1 % 1000 + "Short"];
               }
               else
               {
                  _loc3_ = this.zoneAssetConfig.child("copy")[0]["gameName" + param1 % 1000];
               }
               if(_loc3_ == "")
               {
                  _loc3_ = this.zoneAssetConfig.child("copy")[0]["temporaryPhraseForGames"];
               }
               break;
            case MMOConstants.ZONE_TYPE_CRAFTING:
               _loc3_ = this.zoneAssetConfig.child("copy")[0]["craftName" + param1 % 100000];
               if(_loc3_ == "")
               {
                  _loc3_ = this.zoneAssetConfig.child("copy")[0]["temporaryPhraseForCrafts"];
               }
               break;
            default:
               _loc3_ = this.zoneAssetConfig.child("copy")[0]["zoneName" + param1];
         }
         return _loc3_;
      }
      
      public function get allowedStartMeadows() : Array
      {
         return this._allowedStartMeadows;
      }
      
      public function get pendingTarget() : TeleportTarget
      {
         if(!this.isTeleporting)
         {
            log.warn("Received spurious request for pendingTarget, ignoring.");
            return null;
         }
         return this._pendingTarget;
      }
      
      private function postTeleportLoadTimeOut() : void
      {
         log.error("postTeleport timedOut: loadCount " + this._loadCount);
         if(this._loadCount == 0)
         {
            log.debug("postTeleportLoadTimeout attempt to continue");
            this._fsm.stateComplete(this.postTeleportLoadTimeOut,"success");
         }
         else
         {
            AppController.getInstance().panic("postTeleportLoadTimeout, can\'t continue");
         }
      }
      
      public function get pendingDecorationID() : int
      {
         return this._pendingDecorationID;
      }
      
      private function teleportComplete() : void
      {
         log.info("teleportComplete");
         if(!this._mostRecentTarget.isSilent)
         {
            DCWorldManager.getInstance().setLocation(DistributedFairyPlayer.localPlayerFairy.doId,this._mostRecentTarget.realmId,this._mostRecentTarget.zoneId);
         }
         dispatchEvent(new Event(ON_TELEPORT_COMPLETE));
         if(!this._mostRecentTarget.isMultiplayerMiniGame)
         {
            DistributedFairyPlayer.localPlayerFairy.dispatchTeleportComplete();
         }
         this.trackLocation();
         ChatManager.getInstance().changeMuteStatus();
         this._fsm.stateComplete(this.teleportComplete,"success");
      }
      
      private function onSetRealmInterest(param1:uint, param2:uint) : void
      {
         log.info("onSetRealmInterest " + this._preferredRealmId);
      }
      
      private function setRealmInterest() : void
      {
         DCWorldManager.getInstance().setInterest(MMOConstants.COMMUNITY_ALERT_REALM_HANDLE,this._preferredRealmId,MMOConstants.COMMUNITY_ALERTS_ALL,this.onSetRealmInterest);
      }
      
      public function queueBack(param1:Boolean = false) : void
      {
         log.debug("TELEPORTMANAGER queueBack isTeleporting=" + this.isTeleporting + " _fsm.state=" + this._fsm.state + " postTeleportLoad=" + this.postTeleportLoad + " forceHistory=" + param1);
         if(this.isTeleporting && this._fsm.state != this.postTeleportLoad && !param1)
         {
            log.debug("queueBack goint to mostrecenttarget _mostRecentTarget=" + this._mostRecentTarget);
            this.queueTarget(this._mostRecentTarget);
         }
         else
         {
            log.debug("queueBack goint to history _targetHistory[0]=" + this._targetHistory[0]);
            this.queueTarget(this._targetHistory[0]);
         }
      }
      
      public function get history() : Array
      {
         return this._targetHistory;
      }
      
      public function getTeleoportTargetAtIndex(param1:int) : TeleportTarget
      {
         var _loc2_:int = 0;
         var _loc3_:int = 0;
         while(_loc3_ < this._targetHistory.length)
         {
            if(Boolean(this._targetHistory[_loc3_]))
            {
               param1--;
               if(param1 == -1)
               {
                  return TeleportTarget.toZone((this._targetHistory[_loc3_] as TeleportTarget).zoneId);
               }
            }
            _loc3_++;
         }
         return null;
      }
      
      private function zoneEntryValidationComplete(param1:Boolean) : void
      {
         if(param1)
         {
            if(this._targetCandidate.isHome || this._pendingTarget.mode == MMOConstants.TELEPORT_MODE_HOME)
            {
               log.info("teleportToFairyRequestAccepted sending player to home, requesting from realGaurdian " + this._targetCandidate.homeOwnerId);
               RealmGuardian.getInstance().dispatchHomeTeleportRequest(this._targetCandidate.homeOwnerId);
            }
            else
            {
               this._pendingTarget = this._targetCandidate;
               this._fsm.stateComplete(this.waitForResponse,"teleport");
            }
         }
         else
         {
            this.teleportToFairyRequestRejected(this._targetCandidate);
         }
         this._targetCandidate = null;
      }
      
      private function halted() : void
      {
         log.info("TeleportManager is halted");
         addListener(PanelSetManager.getInstance(),PanelSetManager.ENTERING_IDLE,this.onResume);
      }
      
      private function onHalting(param1:Event) : void
      {
         if(this._fsm.state == this.idle)
         {
            this._fsm.stateComplete(this.idle,"halting");
         }
         else
         {
            log.warn("Received spurious onHalting, ignoring.");
         }
      }
      
      private function failAndReset() : void
      {
         log.warn("Teleport failAndReset");
         if(this._failEvent == null)
         {
            this._failEvent = new TeleportFailedEvent(ON_TELEPORT_FAILED,this._pendingTarget);
         }
         dispatchEvent(this._failEvent);
         dispatchEvent(new Event(TELEPORT_IN));
         dispatchEvent(new Event(ON_TELEPORT_COMPLETE));
         this._pendingTarget = null;
         this._pendingDecorationID = 0;
         this._fsm.stateComplete(this.failAndReset,"success");
      }
      
      public function queueTarget(param1:TeleportTarget, param2:Boolean = true, param3:Boolean = false) : void
      {
         if(param3 && !this.isTeleporting)
         {
            this.requestTeleport(param1,param2);
            return;
         }
         if(!this.requestTeleport(param1,param2))
         {
            this._queuedTarget = param1;
         }
      }
      
      public function blockTeleportRequest() : TeleportTarget
      {
         if(this._requested == null)
         {
            log.warn("Multiple blockers responding to teleport request, ignoring.");
            return null;
         }
         var _loc1_:TeleportTarget = this._requested;
         this._requested = null;
         return _loc1_;
      }
      
      private function trackLocation() : void
      {
      }
      
      private function loadZoneData() : void
      {
         log.info("loadZoneData");
         this._loadCount = 0;
         this.incLoadCount("loadZoneData");
         dispatchEvent(new Event(LOAD_ZONE_DATA));
         this.decLoadCount("loadZoneData");
         this._pendingTarget.realm.refreshServerTime();
      }
      
      private function teleportOut() : void
      {
         log.info("teleportOut " + this._pendingTarget.realmId + " " + this._pendingTarget.zoneId);
         if(this._pendingTarget.mode == MMOConstants.TELEPORT_MODE_FAIRY || this._pendingTarget.mode == MMOConstants.TELEPORT_MODE_LOCATION)
         {
            if(this._pendingTarget.realmId != this.preferredRealmId)
            {
               log.debug("setting preferred realm id " + this._pendingTarget.realmId);
               this.setPreferredRealmId(this._pendingTarget.realmId);
            }
         }
         try
         {
            this._numOfInterestsRecieved = 0;
            DCWorldManager.getInstance().setInterest(MMOConstants.INTEREST_CAMERA_HANDLE,this._pendingTarget.realmId,123454321,this.onReceivedNullZoneInterest);
            DCWorldManager.getInstance().setInterest(MMOConstants.COMMUNITY_ALERT_ALLREALM_HANDLE,MMOConstants.ALL_SERVERS_PARENT,123454321,this.onReceivedNullZoneInterest);
         }
         catch(e:Error)
         {
            log.error("teleportOutFailed(" + e.errorID + "): ");
            AppController.getInstance().panic("teleportOutFailed " + e.message,e);
         }
      }
      
      public function teleportToHomeRequestResponse(param1:TeleportTarget, param2:uint, param3:int) : void
      {
         var _loc4_:FairiesHomeRealm = null;
         var _loc5_:int = 0;
         var _loc6_:String = null;
         var _loc7_:String = null;
         if(this._fsm.state == this.waitForResponse)
         {
            log.debug("teleportToHomeRequestResponse lock:" + param2 + " my home " + param1.isMyHome);
            if(param2 == HOME_ZONE_AVAILABLE || param2 == HOME_ZONE_POPULATION_LOCKED && (param1.isMyHome || param1.isMyGarden) || param2 == HOME_ZONE_POPULATION_LOCKED && this._mostRecentTarget.isMultiplayerMiniGame || param2 == HOME_ZONE_POPULATION_LOCKED && param1.realmId == this._mostRecentTarget.realmId && param1.zoneId == this._mostRecentTarget.zoneId || DistributedFairyPlayer.localPlayerFairy is DistributedFairyGM)
            {
               _loc4_ = FairiesHomeRealm.getRealmByDoId(param1.realmId);
               if(_loc4_ != null)
               {
                  this._pendingTarget = param1;
                  this._pendingDecorationID = param3;
                  if(param1.isMyHome || param1.isMyGarden)
                  {
                     _loc5_ = DistributedFairyPlayer.localPlayerFairy.talentId;
                     _loc6_ = "";
                     for(_loc7_ in FairiesConstants.TALENTID)
                     {
                        if(FairiesConstants.TALENTID[_loc7_] == _loc5_)
                        {
                           _loc6_ = _loc7_;
                           break;
                        }
                     }
                     this._pendingTarget.fariyTalent = _loc6_;
                     this._pendingTarget.fairyName = DistributedFairyPlayer.localPlayerFairy.name;
                     if(this.homeTypeOverride > 0)
                     {
                        this._pendingTarget.fairyHomeType = this.homeTypeOverride;
                        this.homeTypeOverride = 0;
                     }
                     else
                     {
                        this._pendingTarget.fairyHomeType = DistributedFairyPlayer.localPlayerFairy.homeType;
                     }
                     if(this.gardenTypeOverride > 0)
                     {
                        this._pendingTarget.fairyGardenType = this.gardenTypeOverride;
                        this.gardenTypeOverride = 0;
                     }
                     else
                     {
                        this._pendingTarget.fairyGardenType = DistributedFairyPlayer.localPlayerFairy.gardenType;
                     }
                     this._pendingTarget.fairyIsMember = !DistributedFairyPlayer.localPlayerFairy.velvetRope;
                     this._fsm.stateComplete(this.waitForResponse,"teleport");
                  }
                  else
                  {
                     WebappRequest.fairiesProfileRequest(this.profileRequestHandler,WebappRequest.PROFILE_TYPE_FAIRY_ID,param1.homeOwnerId);
                  }
                  return;
               }
            }
            log.warn("teleportToHomeRequestResponse rejected");
            this._failEvent = new TeleportFailedEvent(ON_TELEPORT_FAILED,param1,param2);
            this._fsm.stateComplete(this.waitForResponse,"rejected");
         }
         else
         {
            log.warn("Received spurious teleportToHomeRequestResponse, ignoring.");
         }
      }
      
      private function onReceivedNullZoneInterest(param1:uint, param2:uint) : void
      {
         var handle:uint = param1;
         var ctx:uint = param2;
         log.info("onReceivedNullZoneInterest ctx:" + ctx);
         ++this._numOfInterestsRecieved;
         if(this._numOfInterestsRecieved == 2)
         {
            try
            {
               dispatchEvent(new Event(TELEPORT_OUT));
               DCWorldManager.getInstance().setLocation(DistributedFairyPlayer.localPlayerFairy.doId,this._pendingTarget.realmId,MMOConstants.TELEPORT_NULL_ZONE);
               DistributedFairyPlayer.localPlayerFairy.dispatchActualZoneId(this._pendingTarget.zoneId);
               this._fsm.stateComplete(this.teleportOut,"success");
            }
            catch(e:Error)
            {
               log.error("receivedNullZoneInterest Failed(" + e.errorID + ")");
               AppController.getInstance().panic("receivedNullZoneInterestFailed " + e.message,e);
            }
         }
      }
      
      private function teleportOutTimeOut() : void
      {
         log.info("teleportOutTimeOut count:" + this._timeoutCount);
         if(this._timeoutCount < TIMEOUT_LIMIT)
         {
            this._timeoutCount += 1;
            this._fsm.stateComplete(this.teleportOutTimeOut,"success");
         }
         else
         {
            AppController.getInstance().panic("teleportOutTimeOut ");
         }
      }
      
      private function fresh() : void
      {
         log.debug("TeleportManager instantiated, but not initialized.");
      }
      
      private function exitFresh() : void
      {
         log.debug("Initializing TeleportManager");
         this._channelChanger = new ChannelChanger();
         this._preferredRealmId = 0;
         this._targetHistory = new Array();
         var _loc1_:Number = Number(ConfigManager.getInstance().config.teleportManager.timeoutSeconds);
         log.info("Teleport Timeout seconds: " + _loc1_);
         if(_loc1_ > 0)
         {
            this._fsm.setTimeout(_loc1_ * 1000);
         }
         this._allowedStartMeadows = new Array();
         var _loc2_:String = ConfigManager.getInstance().config.teleportManager.initialZones;
         var _loc3_:Array = _loc2_.split(",");
         var _loc4_:int = 0;
         while(_loc4_ < _loc3_.length)
         {
            log.debug("zone: " + _loc3_[_loc4_]);
            this._allowedStartMeadows.push(int(_loc3_[_loc4_]));
            _loc4_++;
         }
         addListener(PanelSetManager.getInstance(),PanelSetManager.ENTERING_HALT,this.onHalting);
      }
      
      private function onReceivedInterest(param1:uint, param2:uint) : void
      {
         var _loc3_:String = null;
         this._targetHistory.unshift(this._mostRecentTarget);
         if(Boolean(this._targetToAddAfterInterest))
         {
            this._targetHistory.unshift(this._targetToAddAfterInterest);
         }
         this._targetToAddAfterInterest = null;
         while(this._targetHistory.length > HISTORY_LENGTH)
         {
            this._targetHistory.pop();
         }
         this._mostRecentTarget = this._pendingTarget;
         this._pendingDecorationID = 0;
         this._loadCount = 0;
         this.incLoadCount("postTeleportLoad");
         log.info("onReceivedInterest");
         if(ExternalInterface.available && DistributedFairyPlayer.localPlayerFairy != null)
         {
            ExternalInterface.call("setDiscordZone",this._pendingTarget.zoneId,DistributedFairyPlayer.localPlayerFairy.name);
         }
         CentralLogger.logClientAction("teleportSuccess" + "|" + this._pendingTarget.zoneName + "|" + this._pendingTarget.realmId + "|" + this._pendingTarget.zoneId + "|");
         if(this._targetHistory.length == 1)
         {
            _loc3_ = "playmode|";
            if(MinSpecManager.getInstance().lowPerformanceMode)
            {
               _loc3_ += "Minimal|";
            }
            else if(MinSpecManager.getInstance().minSpecMode)
            {
               _loc3_ += "Basic|";
            }
            else
            {
               _loc3_ += "Normal|";
            }
            if(DistributedFairyPlayer.localPlayerFairy.velvetRope == 0)
            {
               _loc3_ += "true";
            }
            else
            {
               _loc3_ += "false";
            }
            CentralLogger.dispatchMessage("playmode",_loc3_,DistributedFairyPlayer.localPlayerFairy.dislId,DistributedFairyPlayer.localPlayerFairy.doId);
         }
         this._pendingTarget = null;
         dispatchEvent(new Event(TELEPORT_IN));
         this._fsm.stateComplete(this.teleportIn,"success");
      }
      
      public function incLoadCount(param1:String = null) : void
      {
         if(this.isDataLoadingState())
         {
            ++this._loadCount;
            log.info("incLoadCount from " + param1 + " == " + this._loadCount);
         }
         else
         {
            log.warn("Invalid call to incLoadCount() from " + param1 + ", ignoring");
         }
      }
      
      private function loadZoneDataTimeOut() : void
      {
         log.error("loadZoneData timedOut: loadCount " + this._loadCount);
         if(this._loadCount == 0)
         {
            log.debug("loadZoneDataTimeOut attempt to continue");
            this._fsm.stateComplete(this.loadZoneDataTimeOut,"success");
         }
         else
         {
            AppController.getInstance().panic("loadZoneDataTimeOut, can\'t continue");
         }
      }
      
      public function teleportToFairyRequestRejected(param1:TeleportTarget) : void
      {
         if(this._fsm.state == this.waitForResponse && this._pendingTarget.fairyId == param1.fairyId)
         {
            this._failEvent = new TeleportFailedEvent(ON_TELEPORT_FAILED,param1);
            this._fsm.stateComplete(this.waitForResponse,"rejected");
         }
         else
         {
            log.warn("Received spurious teleportToFairyRequestRejected, ignoring.");
         }
      }
      
      public function get zoneAssetConfig() : XML
      {
         return ConfigManager.getInstance().getTable("zoneAssets");
      }
      
      public function get mostRecentMeadow() : TeleportTarget
      {
         var _loc1_:int = 0;
         var _loc2_:int = 0;
         while(_loc2_ < this._targetHistory.length)
         {
            if(Boolean(this._targetHistory[_loc2_]))
            {
               if(this._targetHistory[_loc2_].zoneType == MMOConstants.ZONE_TYPE_DEFAULT && !this._targetHistory[_loc2_].isSilent)
               {
                  _loc1_ = int(this._targetHistory[_loc2_].zoneId);
                  break;
               }
            }
            _loc2_++;
         }
         if(!_loc1_)
         {
            _loc1_ = int(DistributedFairyPlayer.localPlayerFairy.lastMeadow);
         }
         if(!_loc1_)
         {
            _loc1_ = TeleportTarget.DEFAULT_ENTRY_ZONE;
         }
         return TeleportTarget.toZone(_loc1_);
      }
      
      private function onAllRealmInterest(param1:uint, param2:uint) : void
      {
         log.info("onAllRealmInterest");
      }
      
      private function teleportIn() : void
      {
         log.info("teleportIn");
         ActivityManager.getInstance().clearPause();
         DistributedFairyPlayer.localPlayerFairy.dispatchRoomID(this._pendingTarget.isGarden ? MMOConstants.ROOM_TYPE_GARDEN : MMOConstants.ROOM_TYPE_HOME);
         ActivityManager.getInstance().setDecoratingStatus(false);
         CentralLogger.logClientAction("teleportSetInterestInNewZone" + "|" + this._pendingTarget.zoneName + "|" + this._pendingTarget.realmId + "|" + this._pendingTarget.zoneId + "|");
         Util.gcSweepHack();
         try
         {
            DCWorldManager.getInstance().setInterest(MMOConstants.INTEREST_CAMERA_HANDLE,this._pendingTarget.realmId,this._pendingTarget.zoneId,this.onReceivedInterest);
            DCWorldManager.getInstance().setInterest(MMOConstants.COMMUNITY_ALERT_ALLREALM_HANDLE,MMOConstants.ALL_SERVERS_PARENT,this._pendingTarget.zoneId,this.onAllRealmInterest);
         }
         catch(e:Error)
         {
            AppController.getInstance().panic("teleportInFailed",e);
         }
      }
      
      public function get preferredRealmId() : uint
      {
         return this._preferredRealmId;
      }
      
      public function setPreferredRealmId(param1:uint) : void
      {
         this._preferredRealmId = param1;
         this.setRealmInterest();
      }
      
      public function startLoadRealms() : void
      {
         this._fsm.stateComplete(this.idle,"getRealms");
      }
      
      public function get isTeleporting() : Boolean
      {
         return this._fsm.state != this.idle && this._fsm.state != this.halted;
      }
      
      private function profileRequestHandler(param1:WebappRequest, param2:Boolean) : void
      {
         var _loc5_:String = null;
         if(!param2)
         {
            this._failEvent = new TeleportFailedEvent(ON_TELEPORT_FAILED,this._pendingTarget,0);
            this._fsm.stateComplete(this.waitForResponse,"rejected");
            return;
         }
         var _loc3_:int = int(param1.response.fairies.fairy.talent[0]);
         var _loc4_:String = "";
         for(_loc5_ in FairiesConstants.TALENTID)
         {
            if(FairiesConstants.TALENTID[_loc5_] == _loc3_)
            {
               _loc4_ = _loc5_;
               break;
            }
         }
         this._pendingTarget.fariyTalent = _loc4_;
         this._pendingTarget.fairyName = param1.response.fairies.fairy.name;
         if(this.homeTypeOverride > 0)
         {
            this._pendingTarget.fairyHomeType = this.homeTypeOverride;
            this.homeTypeOverride = 0;
         }
         else
         {
            this._pendingTarget.fairyHomeType = param1.response.fairies.fairy.home_type_id;
         }
         if(this.gardenTypeOverride > 0)
         {
            this._pendingTarget.fairyGardenType = this.gardenTypeOverride;
            this.gardenTypeOverride = 0;
         }
         else
         {
            this._pendingTarget.fairyGardenType = param1.response.fairies.fairy.garden_type_id;
         }
         this._pendingTarget.fairyIsMember = int(param1.response.fairies.fairy.member_days) >= 0;
         log.debug("profileRequestHandler " + this._pendingTarget.fairyName + ":" + this._pendingTarget.fariyTalent);
         this._fsm.stateComplete(this.waitForResponse,"teleport");
      }
      
      private function idle() : void
      {
         var _loc1_:TeleportTarget = null;
         log.info("TeleportManager is idle");
         log.debug("CALLED TELEPORTMANAGER idle - requestTeleport _queuedTarget=" + this._queuedTarget);
         if(Boolean(this._queuedTarget))
         {
            _loc1_ = this._queuedTarget;
            this._queuedTarget = null;
            this.requestTeleport(_loc1_);
         }
      }
      
      private function onDCWorldDisconnect(param1:Event) : void
      {
         this._loadCount = 0;
         this._fsm.stateComplete(this._fsm.state,"disconnect");
      }
      
      private function isDataLoadingState() : Boolean
      {
         return this._fsm.state == this.loadZoneData || this._fsm.state == this.postTeleportLoad || this._fsm.state == this.teleportIn;
      }
      
      public function requestTeleport(param1:TeleportTarget, param2:Boolean = true) : Boolean
      {
         var _loc3_:IRDistributedFairyPlayer = null;
         var _loc4_:DistributedFairyPlayer = null;
         Util.gcSweepHack();
         if(this._fsm.state != this.idle)
         {
            log.warn("Requested Teleport at invalid state, ignoring");
            return false;
         }
         if(!DistributedFairyPlayer.localPlayerFairy)
         {
            log.warn("Requested Teleport for disconnected player");
            return false;
         }
         if(param1.mode == MMOConstants.TELEPORT_MODE_FAIRY)
         {
            _loc4_ = DistributedFairyBase.getFairyByDoId(param1.fairyId) as DistributedFairyPlayer;
            if(_loc4_ != null && _loc4_.roomID == DistributedFairyPlayer.localPlayerFairy.roomID)
            {
               DistributedFairyPlayer.localPlayerFairy.moveNextTo(_loc4_.x,_loc4_.y);
               dispatchEvent(new Event(TELEPORT_FLY_TO_FAIRY_SAME_MEADOW));
               return false;
            }
         }
         this._requested = param1;
         if(param2)
         {
            dispatchEvent(new Event(POLL_FOR_BLOCKERS));
         }
         if(this._requested == null)
         {
            return false;
         }
         this._requested = null;
         CentralLogger.logClientAction("teleportRequested" + "|" + param1.zoneName + "|" + param1.realmId + "|" + param1.zoneId + "|");
         this._timeoutCount = 0;
         this._failEvent = null;
         switch(param1.mode)
         {
            case MMOConstants.TELEPORT_MODE_FAIRY:
               DistributedFairyPlayer.localPlayerFairy.dispatchTeleportRequestTo(param1.fairyId);
               this._pendingTarget = param1;
               this._fsm.stateComplete(this.idle,"wait");
               break;
            case MMOConstants.TELEPORT_MODE_LOCATION:
            case MMOConstants.TELEPORT_MODE_GAME:
               this._pendingTarget = param1;
               this._fsm.stateComplete(this.idle,"teleport");
               break;
            case MMOConstants.TELEPORT_MODE_HOME:
               if(FriendsManager.getInstance().isOnline(param1.fairyId))
               {
                  DistributedFairyPlayer.localPlayerFairy.dispatchTeleportRequestTo(param1.fairyId);
                  this._pendingTarget = param1;
               }
               else
               {
                  this._pendingTarget = param1;
                  RealmGuardian.getInstance().dispatchHomeTeleportRequest(param1.homeOwnerId);
               }
               this._fsm.stateComplete(this.idle,"wait");
               break;
            case MMOConstants.TELEPORT_MODE_GAME_MULTIPLAYER:
               this._pendingTarget = param1;
               this._fsm.stateComplete(this.idle,"teleport");
               break;
            default:
               log.warn("Unknown Teleport Mode, ignoring");
               return false;
         }
         if(Boolean(DistributedFairyPlayer.localPlayerFairy) && DistributedFairyPlayer.localPlayerFairy.lastItemEvent > 0)
         {
            DistributedFairyPlayer.localPlayerFairy.dispatchItemEvent(0,0,0,0);
         }
         return true;
      }
      
      public function announceDCLibLoad() : void
      {
         if(this._fsm.state == this.loadZoneData)
         {
            dispatchEvent(new Event(DC_LIBS_LOADED));
         }
      }
      
      private function checkIfLoadComplete() : void
      {
         log.debug("checkIfLoadComplete: " + this._loadCount);
         if(this._loadCount == 0)
         {
            this._fsm.stateComplete(this._fsm.state,"success");
         }
      }
      
      private function afterIdle() : void
      {
         if(this._fsm.state != this.halted)
         {
            dispatchEvent(new Event(REQUEST_TELEPORT));
         }
      }
      
      public function addZoneToHistoryAfterInterest(param1:TeleportTarget) : void
      {
         this._targetToAddAfterInterest = param1;
      }
      
      private function loadRealms() : void
      {
         DCWorldManager.getInstance().setInterest(MMOConstants.INTEREST_DISTRICT_HANDLE,MMOConstants.DISTRICT_HOME_PARENT,MMOConstants.DISTRICT_HOME_ZONE,this.onLoadRealmsSetInterest);
      }
      
      private function onLoadRealmsSetInterest(param1:uint, param2:uint) : void
      {
         this._fsm.stateComplete(this.loadRealms,"success");
         dispatchEvent(new Event(ON_DISTIRICTS_LOADED));
      }
      
      public function teleportToFairyRequestAccepted(param1:TeleportTarget) : void
      {
         if(this._fsm.state == this.waitForResponse && this._pendingTarget.fairyId == param1.fairyId)
         {
            this._targetCandidate = param1;
            this._pendingTarget.isGarden = this._targetCandidate.isGarden;
            this.validateZoneEntryForLocalFairy(param1.zoneId,this.zoneEntryValidationComplete);
         }
         else
         {
            log.warn("Received spurious teleportToFairyRequestAccepted, ignoring.");
         }
      }
      
      public function get currentTarget() : TeleportTarget
      {
         if(this._pendingTarget == null)
         {
            return this._mostRecentTarget;
         }
         return this._pendingTarget;
      }
      
      private function onCommunityAlertsSetInterest(param1:uint, param2:uint) : void
      {
         log.debug("onCommunityAlertsSetInterest");
      }
      
      private function onResume(param1:Event) : void
      {
         if(this._fsm.state == this.halted)
         {
            removeListener(PanelSetManager.getInstance(),PanelSetManager.ENTERING_IDLE,this.onResume);
            this._fsm.stateComplete(this.halted,"resume");
         }
         else
         {
            log.warn("Received spurious onResume, ignoring.");
         }
      }
      
      public function getWildernessName(param1:int) : String
      {
         var name:String = null;
         var adventures:XMLList = null;
         var wildernessId:int = 0;
         var adventureId:int = param1;
         name = "";
         adventures = this.adventureIndexConfig.adventure.(@adventureID == adventureId);
         if(Boolean(adventures.length()) && Boolean(adventures.attribute("wildernessId").length()))
         {
            wildernessId = int(adventures[0].@wildernessId);
            name = this.zoneAssetConfig.child("copy")[0]["wilderness" + wildernessId];
         }
         return name;
      }
      
      private function postTeleportLoad() : void
      {
         dispatchEvent(new Event(POST_TELEPORT_LOAD));
         this.decLoadCount("postTeleportLoad");
      }
      
      public function initializeConfig() : void
      {
         this._fsm.stateComplete(this.fresh,"init");
      }
      
      public function clearQueueTarget() : void
      {
         ActivityManager.getInstance().goingHomeToPlayWithAnimalFriend = false;
         dispatchEvent(new Event(TELEPORT_QUEUE_CLEARED));
         this._queuedTarget = null;
      }
      
      public function isFairyAllowedInCurrentMeadow(param1:uint) : Boolean
      {
         return DistributedMeadow.currentZone.isFairyAllowed(param1);
      }
      
      private function waitForResponse() : void
      {
         log.info("Need to fetch information for teleport...");
      }
      
      public function get mostRecentTarget() : TeleportTarget
      {
         if(this._mostRecentTarget == null)
         {
            return this._pendingTarget;
         }
         return this._mostRecentTarget;
      }
      
      public function decLoadCount(param1:String = null) : void
      {
         if(this.isDataLoadingState())
         {
            --this._loadCount;
            log.info("decLoadCount loadcount from " + param1 + " == " + this._loadCount);
            if(this._loadCount < 0)
            {
               log.warn("decLoadCount loadcount from " + param1 + " == " + this._loadCount);
               this._loadCount = 0;
            }
            this.checkIfLoadComplete();
         }
         else
         {
            log.warn("Invalid call to decLoadCount(), ignoring");
         }
      }
   }
}

