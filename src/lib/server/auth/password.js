import { hash, verify } from "@node-rs/argon2";

// Pre-computed argon2id hash of a random throwaway password. Unknown accounts
// are verified against it so the response time does not reveal whether the
// account exists.
export const DUMMY_PASSWORD_HASH =
    "$argon2id$v=19$m=19456,t=2,p=1$sENEdrILccNy8aqBBjVPJw$kS58d2BzFhnRKMWzNCOEYGNWgHzj5eiUU6glyw58hdg";

export async function hashPassword(password) {
    return await hash(password, {
        memoryCost: 19456,
        timeCost: 2,
        outputLen: 32,
        parallelism: 1,
    });
}

export async function verifyPassword(hash, password) {
    return await verify(hash, password);
}
