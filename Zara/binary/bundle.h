#pragma once
#include "common.h"
#include "json.h"
#include "openssl.h"
#include <vector>

class ZBundle
{
public:
	ZBundle();

public:
	bool SignFolder(MSignAsset* pSignAsset,
					const string& strFolder,
					const string& strBundleId,
					const string& strBundleVersion,
					const string& strDisplayName,
					const vector<string>& arrDylibFiles,
					bool bForce,
					bool bWeakInject,
					bool bEnableCache);

public:
	bool SignNode(jvalue& jvNode);
	void GetNodeChangedFiles(jvalue& jvNode);
	void GetChangedFiles(jvalue& jvNode, vector<string>& arrChangedFiles);
	bool ModifyPluginsBundleId(const string& strOldBundleId, const string& strNewBundleId);
	bool ModifyBundleInfo(const string& strBundleId, const string& strBundleVersion, const string& strDisplayName);

public:
public:
	bool FindAppFolder(const string& strFolder, string& strAppFolder);
	bool GetObjectsToSign(const string& strFolder, jvalue& jvInfo);
	bool GetSignFolderInfo(const string& strFolder, jvalue& jvNode, bool bGetName = false);

public:
	bool GenerateCodeResources(const string& strFolder, jvalue& jvCodeRes);

public:
	bool			m_bForceSign;
	bool			m_bWeakInject;
	MSignAsset*		m_pSignAsset;
	vector<string>	m_arrInjectDylibs;

public:
	string			m_strAppFolder;
};
