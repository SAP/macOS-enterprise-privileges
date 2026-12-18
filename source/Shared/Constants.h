/*
    Constants.h
    Copyright 2016-2026 SAP SE
     
    Licensed under the Apache License, Version 2.0 (the "License");
    you may not use this file except in compliance with the License.
    You may obtain a copy of the License at
     
    http://www.apache.org/licenses/LICENSE-2.0
     
    Unless required by applicable law or agreed to in writing, software
    distributed under the License is distributed on an "AS IS" BASIS,
    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
    See the License for the specific language governing permissions and
    limitations under the License.
*/

#define kMTAppName                                  @"Privileges"
#define kMTDaemonMachServiceName                    @"corp.sap.privileges.daemon.xpc"
#define kMTAgentMachServiceName                     @"corp.sap.privileges.agent.xpc"
#define kMTHelperMachServiceName                    @"corp.sap.privileges.helper.xpc"
#define kMTExtensionMachServiceName                 @"corp.sap.privileges.extension.xpc"
#define kMTXPCServiceName                           @"corp.sap.privileges.xpcservice"
#define kMTQueuedEventsPlistName                    @"QueuedEvents.plist"
#define kMTAppBundleIdentifier                      @"corp.sap.privileges"
#define kMTAgentBundleIdentifier                    @"corp.sap.privileges.agent"
#define kMTCLIBundleIdentifier                      @"corp.sap.privileges.cli"
#define kMTExtensionBundleIdentifier                @"corp.sap.privileges.extension"
#define kMTHelperBundleIdentifier                   @"corp.sap.privileges.helper"
#define kMTAuthRightName                            "corp.sap.privileges.auth"
#define kMTAppGroupIdentifier                       @"7R5ZEU67FQ.corp.sap.privileges"
#define kMTDockTilePluginBundleIdentifier           @"corp.sap.privileges.docktileplugin"
#define kMTErrorDomain                              @"corp.sap.privileges.ErrorDomain"
#define kMTWebhookEventTypeGranted                  @"corp.sap.privileges.granted"
#define kMTWebhookEventTypeRevoked                  @"corp.sap.privileges.revoked"
#define kMTGitHubURL                                @"https://github.com/SAP/macOS-enterprise-privileges"
#define kMTDiskutilPath                             @"/usr/sbin/diskutil"
#define kMTspctlPath                                @"/usr/sbin/spctl"
#define kMTUsagePolicyFileBasePath                  @"/Library/Application Support/Privileges/Policy"
#define kMTAdminBudgetStateFilePathSuffix           @"Library/Application Support/corp.sap.privileges/AdminBudget.state"

#define kMTAdminGroupID                             80
#define kMTExpirationDefault                        20
#define kMTReasonMinLengthDefault                   10
#define kMTReasonMaxLengthDefault                   250
#define kMTFixedExpirationIntervals                 @[@0, @5, @10, @20, @30, @60]
#define kMTRemoteLoggingRetryIntervals              @[@300, @900, @1800, @3600]
#define kMTRevokeAtLoginThreshold                   60
#define kMTQueuedEventsMaxDefault                   20
#define kMTQueuedEventsTreatAsDelayedInterval       5
#define kMTRenewalNotificationIntervalDefault       1
#define kMTMaximumPolicySize                        5242880
#define kMTAdminBudgetDefault                       0
#define kMTAdminBudgetMax                           1439

#define kMTEnforcedPrivilegeTypeNone                @"none"
#define kMTEnforcedPrivilegeTypeAdmin               @"admin"
#define kMTEnforcedPrivilegeTypeUser                @"user"

#define kMTRemoteLoggingServerTypeSyslog            @"syslog"
#define kMTRemoteLoggingServerTypeWebhook           @"webhook"

// NSUserDefaults
#define kMTDefaultsExpirationIntervalKey                    @"ExpirationInterval"
#define kMTDefaultsExpirationIntervalMaxKey                 @"ExpirationIntervalMax"
#define kMTDefaultsMaxIntervalInitialKey                    @"MaxIntervalInitial"
#define kMTDefaultsEnforcePrivilegesKey                     @"EnforcePrivileges"
#define kMTDefaultsAuthRequiredKey                          @"RequireAuthentication"
#define kMTDefaultsAuthCLIBiometricsAllowedKey              @"AllowCLIBiometricAuthentication"
#define kMTDefaultsAuthRequireBiometricsKey                 @"RequireBiometricAuthentication"
#define kMTDefaultsAuthBiometricsFallbackTypeKey            @"BiometricsFallbackType"
#define kMTDefaultsLimitToUserKey                           @"LimitToUser"
#define kMTDefaultsLimitToGroupKey                          @"LimitToGroup"
#define kMTDefaultsRequireReasonKey                         @"ReasonRequired"
#define kMTDefaultsReasonMinLengthKey                       @"ReasonMinLength"
#define kMTDefaultsReasonMaxLengthKey                       @"ReasonMaxLength"
#define kMTDefaultsReasonPresetsKey                         @"ReasonPresetList"
#define kMTDefaultsReasonCheckingEnabledKey                 @"ReasonCheckingEnabled"
#define kMTDefaultsReasonStrictPresetsKey                   @"ReasonStrictPresetList"
#define kMTDefaultsRemoteLoggingKey                         @"RemoteLogging"
#define kMTDefaultsRemoteLoggingServerTypeKey               @"ServerType"
#define kMTDefaultsRemoteLoggingServerAddressKey            @"ServerAddress"
#define kMTDefaultsRemoteLoggingSyslogOptionsKey            @"SyslogOptions"
#define kMTDefaultsRemoteLoggingSyslogServerPortKey         @"ServerPort"
#define kMTDefaultsRemoteLoggingSyslogUseTLSKey             @"UseTLS"
#define kMTDefaultsRemoteLoggingSyslogFacilityKey           @"LogFacility"
#define kMTDefaultsRemoteLoggingSyslogSeverityKey           @"LogSeverity"
#define kMTDefaultsRemoteLoggingSyslogMaxSizeKey            @"MaximumMessageSize"
#define kMTDefaultsRemoteLoggingSyslogFormatKey             @"MessageFormat"
#define kMTDefaultsRemoteLoggingSyslogSDKey                 @"StructuredData"
#define kMTDefaultsRemoteLoggingWebhookDataKey              @"WebhookCustomData"
#define kMTDefaultsRemoteLoggingWebhookHeaderFieldsKey      @"WebhookAdditionalHeaderFields"
#define kMTDefaultsRemoteLoggingQueueEventsKey              @"QueueUnsentEvents"
#define kMTDefaultsRemoteLoggingQueuedEventsMaxKey          @"QueuedEventsMax"
#define kMTDefaultsHideOtherWindowsKey                      @"HideOtherWindows"
#define kMTDefaultsRevokeAtLoginKey                         @"RevokePrivilegesAtLogin"
#define kMTDefaultsRevokeAfterSystemTimeChangeKey           @"RevokePrivilegesAfterSystemTimeChange"
#define kMTDefaultsRevokeOnScreenLockKey                    @"RevokePrivilegesOnScreenLock"
#define kMTDefaultsRevokeAtLoginExcludedUsersKey            @"RevokeAtLoginExcludedUsers"
#define kMTDefaultsRevokeAfterTimeChangeExcludedUsersKey    @"RevokeAfterTimeChangeExcludedUsers"
#define kMTDefaultsRevokeOnScreenLockExcludedUsersKey       @"RevokeOnScreenLockExcludedUsers"
#define kMTDefaultsAutomaticRevocationExcludedUsersKey      @"AutomaticRevocationExcludedUsers"
#define kMTDefaultsPostChangeExecutablePathKey              @"PostChangeExecutablePath"
#define kMTDefaultsPostChangeExecutableChecksumKey          @"PostChangeExecutableChecksum"
#define kMTDefaultsPostChangeActionOnGrantOnlyKey           @"PostChangeActionOnGrantOnly"
#define kMTDefaultsAgentTimerExpirationKey                  @"TimerExpires"
#define kMTDefaultsUnhideOtherWindowsKey                    @"UnhideOtherWindows"
#define kMTDefaultsHideSettingsButtonKey                    @"HideSettingsButton"
#define kMTDefaultsHideSettingsFromDockMenuKey              @"HideSettingsFromDockMenu"
#define kMTDefaultsHideSettingsFromStatusItemKey            @"HideSettingsFromStatusItem"
#define kMTDefaultsAllowPrivilegeRenewalKey                 @"AllowPrivilegeRenewal"
#define kMTDefaultsRenewalFollowsAuthSettingKey             @"RenewalFollowsAuthSetting"
#define kMTDefaultsRenewalNotificationIntervalKey           @"RenewalNotificationInterval"
#define kMTDefaultsAutoRenewalProcessPathsKey               @"AutoRenewalProcessPaths"
#define kMTDefaultsHideHelpButtonKey                        @"HideHelpButton"
#define kMTDefaultsHelpButtonCustomURLKey                   @"HelpButtonCustomURL"
#define kMTDefaultsPassReasonToExecutableKey                @"PassReasonToExecutable"
#define kMTDefaultsShowInMenuBarKey                         @"ShowInMenuBar"
#define kMTDefaultsShowRemainingTimeInMenuBarKey            @"ShowRemainingTimeInMenuBar"
#define kMTDefaultsSettingsSelectedTabKey                   @"SettingsSelectedTab"
#define kMTDefaultsEnableSmartCardSupportKey                @"EnableSmartCardSupport"
#define kMTDefaultsRenewalCustomActionKey                   @"RenewalCustomAction"
#define kMTDefaultsRenewalCustomActionPathKey               @"ActionExecutablePath"
#define kMTDefaultsRenewalCustomActionChecksumKey           @"ActionExecutableChecksum"
#define kMTDefaultsRenewalCustomActionIntervalKey           @"ActionNotificationInterval"
#define kMTDefaultsUnexpectedPrivilegeStateKey              @"UnexpectedPrivilegeState"
#define kMTDefaultsForceUpdatePrebootVolumeKey              @"ForceUpdatePrebootVolume"
#define kMTDefaultsIconAppearanceThemeKey                   @"AppleIconAppearanceTheme"
#define kMTDefaultsIconAppearanceTintColorKey               @"AppleIconAppearanceTintColor"
#define kMTDefaultsEnableSystemExtensionKey                 @"EnableSystemExtension"
#define kMTDefaultsUsagePolicyKey                           @"UsagePolicy"
#define kMTDefaultsUsagePolicyAcceptedKey                   @"UsagePolicyAccepted"
#define kMTDefaultsUsagePolicyShowAlwaysKey                 @"UsagePolicyShowAlways"
#define kMTDefaultsAdminBudgetKey                           @"AdminBudget"
#define kMTDefaultsUsedAdminBudgetKey                       @"UsedAdminBudget"
#define kMTDefaultsAdminBudgetDateKey                       @"AdminBudgetDate"
#define kMTDefaultsAdminBudgetExpiredKey                    @"AdminBudgetExpired"
#define kMTDefaultsRequiredProcessPathsKey                  @"RequiredProcessPaths"

// NSNotification
#define kMTNotificationNamePrivilegesDidChange      @"corp.sap.privileges.PrivilegesDidChange"
#define kMTNotificationNameExpirationTimeLeft       @"corp.sap.privileges.ExpirationTimeLeft"
#define kMTNotificationNameConfigDidChange          @"corp.sap.privileges.ConfigDidChange"
#define kMTNotificationCategoryIdentifier           @"corp.sap.privileges.action"
#define kMTNotificationActionIdentifierRenew        @"corp.sap.privileges.action.renew"
#define kMTNotificationNameAdminGroupDidChange      @"corp.sap.privileges.AdminGroupDidChange"
#define kMTNotificationNameScreenIsLocked           @"com.apple.screenIsLocked"
#define kMTNotificationNameProcessStateDidChange    @"corp.sap.privileges.ProcessStateDidChange"

// NSNotification user info keys
#define kMTNotificationKeyTimeLeft                  @"TimeLeft"
#define kMTNotificationKeyPreferencesChanged        @"PreferenceKey"

// System extension status
#define kMTExtensionStatusEnabled       @"enabled"
#define kMTExtensionStatusDisabled      @"disabled"
#define kMTExtensionStatusSuspended     @"suspended"
#define kMTExtensionStatusWaiting       @"waiting for full disk access"

// Logging
#define kMTLogPersistentSubsystem       "com.apple.defaults"
#define kMTLogPersistentCategory        "audit"
