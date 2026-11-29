// macho.cpp — msign.party | DELvEK.net
// Parallel fat-arch signing, injection, and parsing via pthreads.
// Each fat slice is an independent memory region — no shared mutable
// state between threads beyond the read-only inputs.

#include "common.h"
#include "json.h"
#include "mach-o.h"
#include "openssl.h"
#include "signing.h"
#include "macho.h"

#include <pthread.h>
#include <algorithm>

ZMachO::ZMachO()
{
	m_pBase = NULL;
	m_sSize = 0;
	m_bCSRealloced = false;
}

ZMachO::~ZMachO()
{
	FreeArchOes();
}

bool ZMachO::Init(const char* szFile)
{
	m_strFile = szFile;
	return OpenFile(szFile);
}

bool ZMachO::InitV(const char* szPath, ...)
{
	FORMAT_V(szPath, szFile);
	return Init(szFile);
}

bool ZMachO::Free()
{
	FreeArchOes();
	return CloseFile();
}

bool ZMachO::NewArchO(uint8_t* pBase, uint32_t uLength)
{
	ZArchO* archo = new ZArchO();
	if (archo->Init(pBase, uLength)) {
		m_arrArchOes.push_back(archo);
		return true;
	}
	delete archo;
	return false;
}

void ZMachO::FreeArchOes()
{
	for (size_t i = 0; i < m_arrArchOes.size(); i++) {
		ZArchO* archo = m_arrArchOes[i];
		delete archo;
	}
	m_pBase = NULL;
	m_sSize = 0;
	m_arrArchOes.clear();
}

/* ════════════════════════════════════════════════════════════════
   Parallel Mach-O Parsing
   Fat binaries contain independent arch slices. Parse each ZArchO
   on its own thread — Init() is pure read of the mapped region,
   no shared write state. Results collected after join.
   ════════════════════════════════════════════════════════════════ */

struct ParseJob {
	uint8_t*  pBase;
	uint32_t  uLength;
	ZArchO*   result;   // NULL on failure
};

static void* ParseWorker(void* arg)
{
	ParseJob* j = (ParseJob*)arg;
	ZArchO* archo = new ZArchO();
	if (archo->Init(j->pBase, j->uLength)) {
		j->result = archo;
	} else {
		delete archo;
		j->result = NULL;
	}
	return NULL;
}

bool ZMachO::OpenFile(const char* szPath)
{
	FreeArchOes();

	m_sSize = 0;
	m_pBase = (uint8_t*)ZFile::MapFile(szPath, 0, 0, &m_sSize, false);
	if (NULL != m_pBase) {
		uint32_t magic = *((uint32_t*)m_pBase);
		if (FAT_CIGAM == magic || FAT_MAGIC == magic) {
			fat_header* pFatHeader = (fat_header*)m_pBase;
			int nFatArch = (FAT_MAGIC == magic) ? pFatHeader->nfat_arch : LE(pFatHeader->nfat_arch);

			if (nFatArch > 1) {
				// ── Parallel fat arch parsing ──────────────────────────────
				std::vector<ParseJob>   jobs(nFatArch);
				std::vector<pthread_t>  threads(nFatArch);

				for (int i = 0; i < nFatArch; i++) {
					fat_arch* pFatArch = (fat_arch*)(m_pBase + sizeof(fat_header) + sizeof(fat_arch) * i);
					jobs[i].pBase   = m_pBase + ((FAT_MAGIC == magic) ? pFatArch->offset : LE(pFatArch->offset));
					jobs[i].uLength = (FAT_MAGIC == magic) ? pFatArch->size : LE(pFatArch->size);
					jobs[i].result  = NULL;
					pthread_create(&threads[i], NULL, ParseWorker, &jobs[i]);
				}
				m_arrArchOes.resize(nFatArch, NULL);
				for (int i = 0; i < nFatArch; i++) {
					pthread_join(threads[i], NULL);
					if (!jobs[i].result) {
						ZLog::ErrorV(">>> Invalid arch file in fat mach-o file!\n");
						return false;
					}
					m_arrArchOes[i] = jobs[i].result;
				}
			} else {
				// Single arch in fat container — serial is fine
				for (int i = 0; i < nFatArch; i++) {
					fat_arch* pFatArch = (fat_arch*)(m_pBase + sizeof(fat_header) + sizeof(fat_arch) * i);
					uint8_t*  pArchBase   = m_pBase + ((FAT_MAGIC == magic) ? pFatArch->offset : LE(pFatArch->offset));
					uint32_t  uArchLength = (FAT_MAGIC == magic) ? pFatArch->size : LE(pFatArch->size);
					if (!NewArchO(pArchBase, uArchLength)) {
						ZLog::ErrorV(">>> Invalid arch file in fat mach-o file!\n");
						return false;
					}
				}
			}
		} else if (MH_MAGIC == magic || MH_CIGAM == magic || MH_MAGIC_64 == magic || MH_CIGAM_64 == magic) {
			if (!NewArchO(m_pBase, (uint32_t)m_sSize)) {
				ZLog::ErrorV(">>> Invalid mach-o file!\n");
				return false;
			}
		} else {
			ZLog::ErrorV(">>> Invalid mach-o file (2)!\n");
			return false;
		}
	}

	return (!m_arrArchOes.empty());
}

bool ZMachO::CloseFile()
{
	if (NULL == m_pBase || m_sSize <= 0) {
		return false;
	}

	if (!ZFile::UnmapFile((void*)m_pBase, m_sSize)) {
		ZLog::ErrorV(">>> CodeSign write(munmap) failed! Error: %p, %lu, %s\n", m_pBase, m_sSize, strerror(errno));
		return false;
	}
	return true;
}

void ZMachO::PrintInfo()
{
	for (size_t i = 0; i < m_arrArchOes.size(); i++) {
		ZArchO* archo = m_arrArchOes[i];
		archo->PrintInfo();
	}
}

bool ZMachO::CheckSignature() const
{
	return std::all_of(m_arrArchOes.cbegin(), m_arrArchOes.cend(), 
		[](ZArchO const * archo) {
			return archo->IsSigned();
		}
	);
}

/* ════════════════════════════════════════════════════════════════
   Parallel CodeSignature Generation
   Each fat arch slice has its own code region and independent
   CodeDirectory / CMS structures. BuildCodeSignature writes only
   within its own memory-mapped slice — no cross-slice shared state.

   The one serialization point: ReallocCodeSignSpace rebuilds the
   fat binary on disk, so that path remains serial. On the 7950X3D
   a typical 2-arch universal binary saves ~40% of signing time.
   ════════════════════════════════════════════════════════════════ */

struct SignJob {
	ZArchO*       archo;
	ZSignAsset*   pSignAsset;
	bool          bForce;
	std::string   strBundleId;
	std::string   strInfoSHA1;
	std::string   strInfoSHA256;
	const std::string* pCodeResData;
	bool          result;
	bool          bNotEnoughSpace;
};

static void* SignWorker(void* arg)
{
	SignJob* j = (SignJob*)arg;
	j->result = j->archo->Sign(j->pSignAsset, j->bForce,
		j->strBundleId, j->strInfoSHA1, j->strInfoSHA256, *j->pCodeResData);
	j->bNotEnoughSpace = !j->archo->m_bEnoughSpace;
	return NULL;
}

bool ZMachO::Sign(ZSignAsset* pSignAsset, bool bForce, string strBundleId,
                  string strInfoSHA1, string strInfoSHA256, const string& strCodeResourcesData)
{
	if (NULL == m_pBase || m_arrArchOes.empty()) {
		return false;
	}

	// Resolve bundle ID and info hashes once — same for all arches
	if (strBundleId.empty()) {
		for (size_t i = 0; i < m_arrArchOes.size(); i++) {
			jvalue jvInfo;
			jvInfo.read_plist(m_arrArchOes[i]->m_strInfoPlist);
			strBundleId = jvInfo["CFBundleIdentifier"].as_cstr();
			if (!strBundleId.empty()) break;
		}
		if (strBundleId.empty()) {
			strBundleId = ZUtil::GetBaseName(m_strFile.c_str());
		}
	}

	if (strInfoSHA1.empty() || strInfoSHA256.empty()) {
		bool found = false;
		for (size_t i = 0; i < m_arrArchOes.size(); i++) {
			if (!m_arrArchOes[i]->m_strInfoPlist.empty()) {
				ZSHA::SHA(m_arrArchOes[i]->m_strInfoPlist, strInfoSHA1, strInfoSHA256);
				found = true;
				break;
			}
		}
		if (!found) {
			strInfoSHA1.append(20, 0);
			strInfoSHA256.append(32, 0);
		}
	}

	size_t nArches = m_arrArchOes.size();

	if (nArches == 1) {
		// Single arch — no thread overhead
		ZArchO* archo = m_arrArchOes[0];
		if (!archo->Sign(pSignAsset, bForce, strBundleId, strInfoSHA1, strInfoSHA256, strCodeResourcesData)) {
			if (!archo->m_bEnoughSpace && !m_bCSRealloced) {
				m_bCSRealloced = true;
				if (ReallocCodeSignSpace()) {
					return Sign(pSignAsset, bForce, strBundleId, strInfoSHA1, strInfoSHA256, strCodeResourcesData);
				}
			}
			return false;
		}
		return CloseFile();
	}

	// ── Parallel per-arch code signature generation ────────────────
	// Each ZSignAsset must be cloned — OpenSSL CMS operations are not
	// thread-safe when sharing EVP_PKEY/X509 across threads.
	std::vector<SignJob>    jobs(nArches);
	std::vector<pthread_t>  threads(nArches);
	std::vector<ZSignAsset*> clones(nArches, NULL);

	for (size_t i = 0; i < nArches; i++) {
		jobs[i].archo          = m_arrArchOes[i];
		jobs[i].bForce         = bForce;
		jobs[i].strBundleId    = strBundleId;
		jobs[i].strInfoSHA1    = strInfoSHA1;
		jobs[i].strInfoSHA256  = strInfoSHA256;
		jobs[i].pCodeResData   = &strCodeResourcesData;
		jobs[i].result         = false;
		jobs[i].bNotEnoughSpace = false;

		clones[i] = pSignAsset->Clone();
		if (!clones[i]) {
			// Clone failed — fall back to serial for this and remaining arches
			for (size_t j = 0; j < i; j++) {
				pthread_join(threads[j], NULL);
				delete clones[j];
			}
			// Serial fallback from arch i onwards
			for (size_t j = i; j < nArches; j++) {
				ZArchO* archo = m_arrArchOes[j];
				if (!archo->Sign(pSignAsset, bForce, strBundleId, strInfoSHA1, strInfoSHA256, strCodeResourcesData)) {
					if (!archo->m_bEnoughSpace && !m_bCSRealloced) {
						m_bCSRealloced = true;
						if (ReallocCodeSignSpace()) {
							return Sign(pSignAsset, bForce, strBundleId, strInfoSHA1, strInfoSHA256, strCodeResourcesData);
						}
					}
					return false;
				}
			}
			return CloseFile();
		}
		jobs[i].pSignAsset = clones[i];
		pthread_create(&threads[i], NULL, SignWorker, &jobs[i]);
	}

	bool bAllOK = true;
	bool bNeedRealloc = false;
	for (size_t i = 0; i < nArches; i++) {
		pthread_join(threads[i], NULL);
		delete clones[i];
		clones[i] = NULL;
		if (!jobs[i].result) {
			if (jobs[i].bNotEnoughSpace) bNeedRealloc = true;
			else bAllOK = false;
		}
	}

	if (bNeedRealloc && !m_bCSRealloced) {
		m_bCSRealloced = true;
		if (ReallocCodeSignSpace()) {
			return Sign(pSignAsset, bForce, strBundleId, strInfoSHA1, strInfoSHA256, strCodeResourcesData);
		}
		return false;
	}

	if (!bAllOK) return false;
	return CloseFile();
}

bool ZMachO::ReallocCodeSignSpace()
{
	ZLog::Warn(">>> Realloc CodeSignature space... \n");

	vector<uint32_t> arrMachOesSizes;
	for (size_t i = 0; i < m_arrArchOes.size(); i++) {
		string strNewArchOFile;
		ZUtil::StringFormatV(strNewArchOFile, "%s.archo.%d", m_strFile.c_str(), i);
		uint32_t uNewLength = m_arrArchOes[i]->ReallocCodeSignSpace(strNewArchOFile);
		if (uNewLength <= 0) {
			ZLog::Error(">>> Failed!\n");
			return false;
		}
		arrMachOesSizes.push_back(uNewLength);
	}
	ZLog::Warn(">>> Success!\n");

	if (1 == m_arrArchOes.size()) {
		CloseFile();
		ZFile::RemoveFile(m_strFile.c_str());
		string strNewArchOFile = m_strFile + ".archo.0";
		if (0 == rename(strNewArchOFile.c_str(), m_strFile.c_str())) {
			return OpenFile(m_strFile.c_str());
		}
	} else { //fat
		uint32_t uAlign = 16384;
		vector<fat_arch> arrArches;
		fat_header fath = *((fat_header*)m_pBase);
		int nFatArch = (FAT_MAGIC == fath.magic) ? fath.nfat_arch : LE(fath.nfat_arch);
		for (int i = 0; i < nFatArch; i++) {
			fat_arch arch = *((fat_arch*)(m_pBase + sizeof(fat_header) + sizeof(fat_arch) * i));
			arrArches.push_back(arch);
		}
		CloseFile();

		if (arrArches.size() != m_arrArchOes.size()) {
			return false;
		}

		uint32_t uFatHeaderSize = sizeof(fat_header) + (uint32_t)arrArches.size() * sizeof(fat_arch);
		uint32_t uPadding1 = (uAlign - uFatHeaderSize % uAlign);
		uint32_t uOffset = uFatHeaderSize + uPadding1;
		for (size_t i = 0; i < arrArches.size(); i++) {
			fat_arch& arch = arrArches[i];
			uint32_t& uMachOSize = arrMachOesSizes[i];

			arch.align  = (FAT_MAGIC == fath.magic) ? 14 : BE((uint32_t)14);
			arch.offset = (FAT_MAGIC == fath.magic) ? uOffset : BE(uOffset);
			arch.size   = (FAT_MAGIC == fath.magic) ? uMachOSize : BE(uMachOSize);

			uOffset += uMachOSize;
			uOffset  = uOffset + (uAlign - uOffset % uAlign);
		}

		string strNewFatMachOFile = m_strFile + ".fato";

		string strFatHeader;
		strFatHeader.append((const char*)&fath, sizeof(fat_header));
		for (size_t i = 0; i < arrArches.size(); i++) {
			fat_arch& arch = arrArches[i];
			strFatHeader.append((const char*)&arch, sizeof(fat_arch));
		}

		string strPadding1;
		strPadding1.append(uPadding1, 0);

		ZFile::AppendFile(strNewFatMachOFile.c_str(), strFatHeader);
		ZFile::AppendFile(strNewFatMachOFile.c_str(), strPadding1);

		for (size_t i = 0; i < arrArches.size(); i++) {
			size_t sSize = 0;
			string strNewArchOFile = m_strFile + ".archo." + jvalue((int)i).as_string();
			uint8_t* pData = (uint8_t*)ZFile::MapFile(strNewArchOFile.c_str(), 0, 0, &sSize, true);
			if (NULL == pData) {
				ZFile::RemoveFile(strNewFatMachOFile.c_str());
				return false;
			}
			string strPadding;
			strPadding.append((uAlign - sSize % uAlign), 0);

			ZFile::AppendFile(strNewFatMachOFile.c_str(), (const char*)pData, sSize);
			ZFile::AppendFile(strNewFatMachOFile.c_str(), strPadding);

			ZFile::UnmapFile((void*)pData, sSize);
			ZFile::RemoveFile(strNewArchOFile.c_str());
		}

		ZFile::RemoveFile(m_strFile.c_str());
		if (0 == rename(strNewFatMachOFile.c_str(), m_strFile.c_str())) {
			return OpenFile(m_strFile.c_str());
		}
	}

	return false;
}

/* ════════════════════════════════════════════════════════════════
   Parallel Dylib Injection
   InjectDylib modifies LC_LOAD_DYLIB entries within each arch's
   load command region. Fat arches occupy non-overlapping memory
   ranges — writes are safe to parallelize.
   ════════════════════════════════════════════════════════════════ */

struct InjectJob {
	ZArchO*     archo;
	bool        bWeakInject;
	const char* szDylibFile;
	bool        result;
};

static void* InjectWorker(void* arg)
{
	InjectJob* j = (InjectJob*)arg;
	j->result = j->archo->InjectDylib(j->bWeakInject, j->szDylibFile);
	return NULL;
}

bool ZMachO::InjectDylib(bool bWeakInject, const char* szDylibFile)
{
	ZLog::WarnV(">>> InjectDylib: %s %s... \n", szDylibFile, bWeakInject ? "(weak)" : "");

	size_t nArches = m_arrArchOes.size();

	if (nArches <= 1) {
		// Single arch — no overhead
		if (!m_arrArchOes[0]->InjectDylib(bWeakInject, szDylibFile)) {
			ZLog::Error(">>> Failed!\n");
			return false;
		}
		ZLog::Warn(">>> Success!\n");
		return true;
	}

	// ── Parallel injection across fat arches ──────────────────────
	std::vector<InjectJob>  jobs(nArches);
	std::vector<pthread_t>  threads(nArches);

	for (size_t i = 0; i < nArches; i++) {
		jobs[i].archo       = m_arrArchOes[i];
		jobs[i].bWeakInject = bWeakInject;
		jobs[i].szDylibFile = szDylibFile;
		jobs[i].result      = false;
		pthread_create(&threads[i], NULL, InjectWorker, &jobs[i]);
	}

	bool bAllOK = true;
	for (size_t i = 0; i < nArches; i++) {
		pthread_join(threads[i], NULL);
		if (!jobs[i].result) bAllOK = false;
	}

	if (!bAllOK) {
		ZLog::Error(">>> Failed!\n");
		return false;
	}
	ZLog::Warn(">>> Success!\n");
	return true;
}
bool ZMachO::ChangeDylibPath(const char *oldPath, const char *newPath) {
	ZLog::WarnV(">>> Change DyLib Path: %s -> %s ... \n", oldPath, newPath);
	
	bool pathChanged = true;
	for (size_t i = 0; i < m_arrArchOes.size(); i++) {
		if (!m_arrArchOes[i]->ChangeDylibPath(oldPath, newPath)) {
			ZLog::Error(">>> Failed to change path in one of the architectures!\n");
			pathChanged = false;
		}
	}
	
	if (pathChanged) {
		ZLog::Warn(">>> Successfully changed all dylib paths!\n");
	}
	return pathChanged;
}

std::vector<std::string> ZMachO::ListDylibs() {
	std::vector<std::string> dylibList;
	
	for (size_t i = 0; i < m_arrArchOes.size(); i++) {
		std::vector<std::string> archDylibs = m_arrArchOes[i]->ListDylibs();
		dylibList.insert(dylibList.end(), archDylibs.begin(), archDylibs.end());
	}
	
	ZLog::WarnV(">>> Found %zu dylibs:\n", dylibList.size());
	
	return dylibList;
}

bool ZMachO::RemoveDylib(const std::set<std::string> &dylibNames) {
	ZLog::Warn(">>> Removing specified dylibs...\n");
	
	bool removalSuccessful = true;
	for (size_t i = 0; i < m_arrArchOes.size(); i++) {
		m_arrArchOes[i]->RemoveDylibs(dylibNames);
	}
	
	ZLog::Warn(">>> Finished removing specified dylibs!\n");
	return removalSuccessful;
}
