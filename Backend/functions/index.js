import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { defineSecret } from 'firebase-functions/params';
import { onRequest } from 'firebase-functions/v2/https';
import { createApi } from './src/api.js';
import { DriveClient } from './src/drive.js';
import { firestoreFolderStore } from './src/folders.js';

initializeApp();

// { clientId, clientSecret, refreshToken, rootFolderId } — scripts/connect-drive.mjs가 저장한다.
const connection = defineSecret('DRIVE_CONNECTION');
let api;

function getApi() {
  if (api) return api;
  const config = JSON.parse(connection.value());
  const db = getFirestore();
  api = createApi({
    verifyToken: (token) => getAuth().verifyIdToken(token),
    getUser: async (uid) => (await db.collection('users').doc(uid).get()).data(),
    store: firestoreFolderStore(db),
    drive: new DriveClient(config),
    rootFolderId: config.rootFolderId,
  });
  return api;
}

export const drive = onRequest({
  region: 'asia-northeast3', secrets: [connection], invoker: 'public', cors: false,
  memory: '512MiB', timeoutSeconds: 3600, concurrency: 40, maxInstances: 5,
}, (req, res) => getApi()(req, res));
