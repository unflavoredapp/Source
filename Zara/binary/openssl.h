#pragma once
#include "json.h"

class MSignAsset
{
public:
        MSignAsset();

public:
        bool Init(const string& strCertFile, 
                                const string& strPKeyFile,
                                const string& strProvFile,
                                const string& strEntitleFile,
                                const string& strPassword,
                                bool bAdhoc,
                                bool bSHA256Only,
                                bool bSingleBinary);

        bool GenerateCMS(const string& strCDHashData, 
                                                const string& strCDHashesPlist, 
                                                const string& strCodeDirectorySlotSHA1, 
                                                const string& strAltnateCodeDirectorySlot256, 
                                                string& strCMSOutput);

        // Returns a deep copy with duplicated EVP_PKEY and X509 objects.
        // Each thread must have its own Clone() to avoid OpenSSL races.
        // Caller owns the returned pointer and must delete it.
        MSignAsset* Clone() const;

private:
        bool GenerateCMS(void* pscert, 
                                                void* pspkey, 
                                                const string& strCDHashData, 
                                                const string& strCDHashesPlist, 
                                                const string& strCodeDirectorySlotSHA1, 
                                                const string& strAltnateCodeDirectorySlot256, 
                                                string& strCMSOutput);

        bool GetCertSubjectCN(void* cert, string& strSubjectCN);
        bool GetCertSubjectCN(const string& strCertData, string& strSubjectCN);

public:
        static bool             CMSError();
        static void*    GenerateASN1Type(const string& value);
        static bool             GetCertInfo(void* pcert, jvalue& jvCertInfo);
        static bool             GetCMSInfo(uint8_t* pCMSData, uint32_t uCMSLength, jvalue& jvOutput);
        static bool             GetCMSContent(const string& strCMSDataInput, string& strContentOutput);
        static void             ParseCertSubject(const string& strSubject, jvalue& jvSubject);
        static string   ASN1_TIMEtoString(const void* time);

public:
        bool    m_bAdhoc;
        bool    m_bSHA256Only;
        bool    m_bSingleBinary;
        string  m_strTeamId;
        string  m_strSubjectCN;
        string  m_strProvData;
        string  m_strEntitleData;

private:
        void*   m_evpPKey;
        void*   m_x509Cert;

private:
        static const char* s_szAppleDevCACert;
        static const char* s_szAppleRootCACert;
        static const char* s_szAppleDevCACertG3;

public:
        class OpenSSLInit
        {
        public:
                OpenSSLInit();
        };
        static OpenSSLInit s_OpenSSLInit;
};