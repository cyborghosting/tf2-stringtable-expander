#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <dhooks>

// Vanilla maxentries (TF2 Build 11345174, verified directly in engine_srv.so / server_srv.so)
// tableName="downloadables"       maxentries=8192  udat_fixedsize=0 udat_networkbits=0
// tableName="modelprecache"       maxentries=4096  udat_fixedsize=1 udat_networkbits=2
// tableName="genericprecache"     maxentries=512   udat_fixedsize=1 udat_networkbits=2
// tableName="soundprecache"       maxentries=16384 udat_fixedsize=1 udat_networkbits=2
// tableName="decalprecache"       maxentries=512   udat_fixedsize=1 udat_networkbits=2
// tableName="instancebaseline"    maxentries=1024  udat_fixedsize=0 udat_networkbits=0
// tableName="lightstyles"         maxentries=64    udat_fixedsize=0 udat_networkbits=0
// tableName="userinfo"            maxentries=256   udat_fixedsize=0 udat_networkbits=0
// tableName="DynamicModels"       maxentries=4096  udat_fixedsize=1 udat_networkbits=1
// tableName="server_query_info"   maxentries=4     udat_fixedsize=0 udat_networkbits=0
// tableName="ParticleEffectNames" maxentries=8192  (server_srv.so CServerGameDLL::CreateNetworkStringTables: push 0x2000)
// tableName="EffectDispatch"      maxentries=1024
// tableName="VguiScreen"          maxentries=256
// tableName="Materials"           maxentries=1024
// tableName="InfoPanel"           maxentries=128
// tableName="Scenes"              maxentries=8192
// tableName="ServerMapCycle"      maxentries=128
// tableName="ServerPopFiles"      maxentries=128
// tableName="ServerMapCycleMvM"   maxentries=128
// tableName="GameRulesCreation"   maxentries=1
//
// Constraints
// - maxentries must be a power of two, otherwise the CNetworkStringTable constructor calls Host_Error.
// - SVC_CreateStringTable sends maxentries with WriteWord (16 bits), so 65536 or more wraps to 0. The protocol maximum is 32768.
// - Vanilla clients exchange indices of the tables below with fixed bit widths, so the vanilla value is the upper limit.
//   modelprecache 4096 (MAX_MODEL_INDEX_BITS 12), generic/decalprecache 512 (9 bits), soundprecache 16384 (14 bits),
//   ParticleEffectNames 8192 (13 bits), Scenes 8192 (13 bits), EffectDispatch 1024 (10 bits), Materials 1024 (10 bits), VguiScreen 256 (8 bits)
// - maxentries only limits the number of entries. It does not raise the total size sent on connect (SendServerInfo buffer, 288,000 bytes);
//   that buffer also holds the ConVar/signon messages written after the baselines. Byte usage must be monitored separately.

// Game code (SendProps, model/sound indices, etc.) does not depend on the downloadables index width, so it is raised to the protocol maximum (32768).
// (The table's own entry index uses log2(maxentries) bits, but the client derives it from the same maxentries, so both sides stay consistent.)
#define DOWNLOADABLES_MAXENTRIES 32768

// Client-safe limits determined by client index bit widths. In current TF2 the vanilla values already equal these limits, so they are left untouched.
// If a requested value exceeds a limit (raised by a TF2 update or by another plugin), it is left unchanged and only a warning is logged.
static const char g_LimitNames[][] =
{
	"modelprecache", "genericprecache", "soundprecache", "decalprecache", "DynamicModels",
	"ParticleEffectNames", "Scenes", "EffectDispatch", "Materials", "VguiScreen"
};
static const int g_LimitValues[] =
{
	4096, 512, 16384, 512, 4096,
	8192, 8192, 1024, 1024, 256
};

DynamicDetour g_hDHook_CreateStringTable;

public Plugin myinfo =
{
	name 		= "string table expander, for TF2",
	author 		= "PŠΣ™ SHUFEN, sappho.io",
	description = "Port of https://forums.alliedmods.net/showthread.php?t=322106 to TF2, fixes several stringtables that servers can often run up against the limits of",
	version 	= "0.x",
	url 		= ""
};

public void OnPluginStart()
{
	GameData hGameData = new GameData("strtable_expander");
	if (hGameData == null) {
		SetFailState("Cannot load strtable_expander gamedata");
	}

	g_hDHook_CreateStringTable = DynamicDetour.FromConf(hGameData, "CNetworkStringTableContainer::CreateStringTable");

	delete hGameData;

	if (g_hDHook_CreateStringTable == null) {
		SetFailState("Cannot init g_hDHook_CreateStringTable detour");
	}

	g_hDHook_CreateStringTable.Enable(Hook_Pre, DHookCallback_CreateStringTable);
}

static int GetTargetMaxEntries(const char[] tableName, int maxentries)
{
	if (StrEqual(tableName, "downloadables")) {
		return maxentries > DOWNLOADABLES_MAXENTRIES ? maxentries : DOWNLOADABLES_MAXENTRIES;
	}

	for (int i = 0; i < sizeof(g_LimitValues); i++)
	{
		if (StrEqual(tableName, g_LimitNames[i]))
		{
			if (maxentries > g_LimitValues[i])
			{
				LogError("[strtable_expander] tableName=\"%s\" maxentries %d exceeds known client-safe limit %d (left unchanged; verify against current TF2 client)", tableName, maxentries, g_LimitValues[i]);
			}
			return maxentries;
		}
	}

	return maxentries;
}

public MRESReturn DHookCallback_CreateStringTable(Address pThis, DHookReturn hReturn, DHookParam hParams)
{
	char tableName[MAX_NAME_LENGTH];
	hParams.GetObjectVarString(1, 0, ObjectValueType_String, tableName, sizeof(tableName));
	int maxentries = hParams.Get(2);

	int _maxentries = GetTargetMaxEntries(tableName, maxentries);

	if (_maxentries != maxentries)
	{
		// maxentries must be a power of two and is sent with WriteWord (16 bits).
		if (_maxentries <= 0 || _maxentries > 32768 || (_maxentries & (_maxentries - 1)) != 0)
		{
			LogError("[strtable_expander] invalid maxentries %d for tableName=\"%s\", keeping %d", _maxentries, tableName, maxentries);
			return MRES_Ignored;
		}

		hParams.Set(2, _maxentries);

		LogMessage("[strtable_expander] overrode maxentries for tableName=\"%s\" %d -> %d", tableName, maxentries, _maxentries);
		return MRES_ChangedHandled;
	}

	return MRES_Ignored;
}
