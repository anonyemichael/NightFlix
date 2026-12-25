const asar = require('@electron/asar');
const path = require('path');
const fs = require('fs');

async function run() {
  const staging = path.join(__dirname, '..', 'app_staging');
  fs.rmSync(staging, { recursive: true, force: true });
  fs.mkdirSync(staging, { recursive: true });

  // Copy package.json
  fs.copyFileSync(path.join(__dirname, '..', 'package.json'), path.join(staging, 'package.json'));

  // Copy dist and electron
  fs.cpSync(path.join(__dirname, '..', 'dist'), path.join(staging, 'dist'), { recursive: true });
  fs.cpSync(path.join(__dirname, '..', 'electron'), path.join(staging, 'electron'), { recursive: true });

  const destAsar = path.join(__dirname, '..', 'dist-electron', 'win-unpacked', 'resources', 'app.asar');
  await asar.createPackage(staging, destAsar);
  console.log('Successfully created app.asar at', destAsar);
  fs.rmSync(staging, { recursive: true, force: true });
}

run().catch(console.error);
