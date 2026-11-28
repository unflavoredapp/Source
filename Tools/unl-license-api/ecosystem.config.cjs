module.exports = {
  apps: [{
    name: 'unl-license-api',
    cwd: '/opt/unl-license-api',
    script: 'server.js',
    instances: 1,
    exec_mode: 'fork',
    env_file: '/opt/unl-license-api/.env',
    env: {
      PORT: 3010,
      UNL_DATA_DIR: '/opt/unl-license-api/data'
    }
  }]
};
