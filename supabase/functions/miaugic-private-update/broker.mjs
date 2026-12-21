const api = 'https://api.github.com/repos/claralimasilva/miaugic';
const mime = 'application/vnd.android.package-archive';
const max = 160 * 1024 * 1024;
const headers = {'Cache-Control':'private, no-store', 'X-Content-Type-Options':'nosniff', Vary:'Authorization'};
const fail = (status) => new Response(null,{status,headers});

export function handler(cfg, request = fetch) {
  const allowed = new Set((cfg.allowed ?? '').split(',').map(x => x.trim()).filter(x => /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x)));
  return async (req) => {
    if (req.method !== 'GET') return fail(405);
    const tags = new URL(req.url).searchParams.getAll('tag');
    if (tags.length !== 1 || !/^v\d{1,8}\.\d{1,8}\.\d{1,8}$/.test(tags[0])) return fail(400);
    const auth = req.headers.get('Authorization') ?? '';
    if (auth.length > 16384 || !/^Bearer [\w.-]+$/.test(auth)) return fail(401);
    if (!allowed.size || !cfg.token || !cfg.key || !/^https:\/\/[a-z0-9]+\.supabase\.co\/?$/.test(cfg.url ?? '')) return fail(503);
    const signal = AbortSignal.timeout(120000);
    const init = {redirect:'manual',signal};
    try {
      // Supabase Auth validates the access token and returns its verified user.
      const identity = await request(new URL('/auth/v1/user',cfg.url),{...init,headers:{Authorization:auth,apikey:cfg.key}});
      if (identity.status === 401 || identity.status === 403) return fail(401);
      if (!identity.ok) return fail(502);
      const user = await identity.json();
      if (!allowed.has(user.id)) return fail(403);
      const github = {Authorization:'Bearer '+cfg.token, 'X-GitHub-Api-Version':'2022-11-28', Accept:'application/vnd.github+json'};
      const metadata = await request(api+'/releases/latest',{...init,headers:github});
      if (metadata.status !== 200) return fail(502);
      const release = await metadata.json();
      if (release.tag_name !== tags[0] || release.draft !== false || release.prerelease !== false) return fail(404);
      const matches = release.assets?.filter(a => a.name === 'miaugic.apk') ?? [];
      if (matches.length !== 1) return fail(502);
      const asset = matches[0];
      if (asset.state !== 'uploaded' || !Number.isSafeInteger(asset.id) || asset.id < 1 ||
          !Number.isSafeInteger(asset.size) || asset.size < 1 || asset.size > max ||
          !/^sha256:[a-f0-9]{64}$/.test(asset.digest)) return fail(502);
      let apk = await request(api+'/releases/assets/'+asset.id,{...init,headers:{...github,Accept:'application/octet-stream'}});
      if (apk.status === 302) {
        const loc = apk.headers.get('Location');
        const target = new URL(loc ?? '');
        if (target.origin !== 'https://release-assets.githubusercontent.com' || target.username || target.password) return fail(502);
        apk = await request(target,{...init});
      }
      if (apk.status !== 200 || !apk.body ||
          ![mime,'application/octet-stream'].includes(apk.headers.get('Content-Type')?.split(';')[0] ?? '') ||
          (apk.headers.has('Content-Length') && apk.headers.get('Content-Length') !== String(asset.size))) return fail(502);
      let received = 0;
      const body = apk.body.pipeThrough(new TransformStream({
        transform(chunk, controller) {
          received += chunk.byteLength;
          if (received > asset.size) throw new Error('APK size mismatch');
          controller.enqueue(chunk);
        },
        flush() {
          if (received !== asset.size) throw new Error('APK size mismatch');
        },
      }));
      return new Response(body,{headers:{...headers,'Content-Type':mime,'Content-Length':String(asset.size),'X-Miaugic-SHA256':asset.digest.slice(7)}});
    } catch {
      return fail(502);
    }
  };
}
