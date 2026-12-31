import { ApiError } from './errors.js';

// 드라이브를 쓸 수 있는 부서. 예전 계정에는 영문 키가 들어 있을 수 있다.
const DEPARTMENTS = new Map([['송도청', 'songdo'], ['songdo', 'songdo']]);

/** 로그인 → 관리자 승인 → 부서 순서로 확인한다. 앱이 보낸 부서·역할은 믿지 않는다. */
export async function authorize(authorization, { verifyToken, getUser }) {
  const token = /^Bearer (\S+)$/.exec(authorization ?? '')?.[1];
  if (!token) throw new ApiError(401, 'unauthenticated', '로그인이 필요합니다.');

  let uid;
  try {
    ({ uid } = await verifyToken(token));
  } catch {
    throw new ApiError(401, 'unauthenticated', '로그인이 만료되었습니다. 다시 로그인해 주세요.');
  }

  const user = await getUser(uid);
  if (user?.status !== 'approved') {
    throw new ApiError(403, 'not_approved', '관리자 승인 후 사용할 수 있습니다.');
  }
  const department = DEPARTMENTS.get(user.department);
  if (!department) {
    throw new ApiError(403, 'wrong_department', '송도청 사용자만 사용할 수 있습니다.');
  }
  return { uid, department, isAdmin: user.role === 'admin' };
}
