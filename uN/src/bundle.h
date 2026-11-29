#pragma once
#include "common.h"
#include "json.h"
#include "openssl.h"
#include <vector>
#include <set>

class ZBundle
{
public:
	ZBundle();

public:
	bool SignFolder(UNAsset* pSignAsset,
					const string& strFolder,
					const string& strBundleId,
					const string& strBundleVersion,
					const string& strDisplayName,
					const vector<string>& arrDylibFiles,
					bool bForce,
					bool bWeakInject,
					bool bEnableCache,
					bool excludeProvisioning);

public:
	bool SignNode(jvalue& jvNode);
	void GetNodeChangedFiles(jvalue& jvNode, bool excludeProvisioning);
	void GetChangedFiles(jvalue& jvNode, vector<string>& arrChangedFiles);
	bool ModifyPluginsBundleId(const string& strOldBundleId, const string& strNewBundleId);
	bool ModifyBundleInfo(const string& strBundleId, const string& strBundleVersion, const string& strDisplayName);

public:
	bool FindAppFolder(const string& strFolder, string& strAppFolder);
	bool GetObjectsToSign(const string& strFolder, jvalue& jvInfo);
	bool GetSignFolderInfo(const string& strFolder, jvalue& jvNode, bool bGetName = false);

public:
	bool GenerateCodeResources(const string& strFolder, jvalue& jvCodeRes);

public:
	bool			m_bForceSign;
	bool			m_bWeakInject;
	UNAsset*		m_pSignAsset;
	vector<string>	m_arrInjectDylibs;
	/// Entitlements before per-bundle wildcard resolution (Fix #7 / #13).
	string			m_strEntitleTemplate;

public:
	static std::set<std::string> s_skipSignPaths;
	static bool IsSignPathSkipped(const std::string& path);
	string			m_strAppFolder;
	string signFailedFiles;

private:
	void ApplyEntitlementsForBundle(const string& strBundleId);
};
