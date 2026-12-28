import { readFileSync } from 'node:fs';
import { after, before, beforeEach, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { collection, deleteDoc, doc, getDoc, getDocs, setDoc, Timestamp, updateDoc } from 'firebase/firestore';

let env;
const at = Timestamp.now();
const signup = (id, extra) => ({ email: `${id}@test.dev`, name: id, department: '송도청', role: 'member', status: 'pending', requestedAt: at, ...extra });
const as = (id) => env.authenticatedContext(id, { email: `${id}@test.dev` }).firestore();
const guest = () => env.unauthenticatedContext().firestore();

before(async () => {
  env = await initializeTestEnvironment({ projectId: 'demo-zakar', firestore: { rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8') } });
});
after(() => env.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await setDoc(doc(db, 'users/boss'), signup('boss', { role: 'admin', status: 'approved' }));
    await setDoc(doc(db, 'users/exboss'), signup('exboss', { role: 'admin', status: 'rejected' }));
    await setDoc(doc(db, 'users/kim'), signup('kim'));
    await setDoc(doc(db, 'departments/d'), { name: '송도청' });
    await setDoc(doc(db, 'driveFolders/f'), { id: 'x' });
  });
});

test('가입 신청은 되지만 스스로 승인·관리자가 될 수 없다', async () => {
  await assertSucceeds(setDoc(doc(as('lee'), 'users/lee'), signup('lee')));
  await assertFails(setDoc(doc(as('a'), 'users/a'), signup('a', { status: 'approved' })));
  await assertFails(setDoc(doc(as('a'), 'users/a'), signup('a', { role: 'admin' })));
  await assertFails(setDoc(doc(as('a'), 'users/a'), signup('a', { approvedAt: at })));
  await assertFails(setDoc(doc(as('a'), 'users/a'), signup('a', { email: 'boss@test.dev' })));
  await assertFails(setDoc(doc(as('a'), 'users/b'), signup('a')));
  for (const change of [{ status: 'approved' }, { role: 'admin' }, { department: '미들청' }]) {
    await assertFails(updateDoc(doc(as('kim'), 'users/kim'), change));
  }
});

test('자기 정보만 읽고 지울 수 있다', async () => {
  await assertSucceeds(getDoc(doc(as('kim'), 'users/kim')));
  await assertFails(getDoc(doc(as('kim'), 'users/boss')));
  await assertFails(getDocs(collection(as('kim'), 'users')));
  await assertFails(deleteDoc(doc(as('kim'), 'users/boss')));
  await assertFails(getDoc(doc(guest(), 'users/kim')));
  await assertSucceeds(deleteDoc(doc(as('kim'), 'users/kim')));
});

test('승인된 관리자는 회원과 부서를 관리한다', async () => {
  const db = as('boss');
  await assertSucceeds(getDocs(collection(db, 'users')));
  await assertSucceeds(updateDoc(doc(db, 'users/kim'), { status: 'approved', approvedAt: at }));
  await assertSucceeds(updateDoc(doc(db, 'users/kim'), { role: 'reporter' }));
  await assertSucceeds(setDoc(doc(db, 'departments/e'), { name: '새 부서' }));
  await assertSucceeds(deleteDoc(doc(db, 'users/kim')));
  await assertFails(getDocs(collection(as('exboss'), 'users')));
});

test('부서 목록은 누구나 읽고 서버 전용 문서는 아무도 못 읽는다', async () => {
  await assertSucceeds(getDocs(collection(guest(), 'departments')));
  await assertFails(setDoc(doc(as('kim'), 'departments/e'), { name: 'x' }));
  await assertFails(getDoc(doc(as('kim'), 'driveFolders/f')));
  await assertFails(getDoc(doc(as('boss'), 'driveFolders/f')));
});
