// Bound UI startup even when session refresh or a network request never settles.
export async function boundedBootstrap(load, timeout = 12000) {
  let timer;
  try {
    return await Promise.race([
      Promise.resolve().then(load),
      new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('No pudimos verificar tu sesión a tiempo. Puedes volver a iniciar sesión.')), timeout); }),
    ]);
  } finally { clearTimeout(timer); }
}
