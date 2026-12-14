module.exports = {
  apps: [
    {
      name: 'websigner-api',
      script: 'server.js',
      cwd: '/opt/websigner-api',
      env: {
        WEBSIGNER_PORT: '3020',
        WEBSIGNER_PUBLIC_BASE: 'https://sign.delvek.net',
        WEBSIGNER_DATA_DIR: '/var/lib/websigner',
        WEBSIGNER_ZSIGN: '/usr/local/bin/zsign',
        OPENSSL_CONF: '/opt/websigner-api/openssl-legacy.cnf',
        NODE_ENV: 'production',
      },
    },
  ],
};
