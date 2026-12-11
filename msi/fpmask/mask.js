// Runs in the page's own JavaScript world before any page script. Replaces values that identify this PC's
// hardware with very common ones:
//   GPU    - WebGL (WEBGL_debug_renderer_info) and WebGPU (GPUAdapterInfo) report an Intel UHD 620 laptop GPU.
//            Rendering itself still uses the real graphics card.
//   screen - screen.width/height/availWidth/availHeight/colorDepth/pixelDepth report 1920x1080, 24-bit.
//            The browser window, page layout and CSS media queries are unchanged.
//   CPU    - navigator.hardwareConcurrency and navigator.deviceMemory report 8 cores and 8 GB.
//            Real performance is unchanged (sites may just start fewer worker threads).
// Wrapped with Proxy so the functions still look native to page scripts.
(() => {
  // Replace a prototype getter with one returning a fixed value.
  const fixGetter = (proto, name, value) => {
    const d = proto && Object.getOwnPropertyDescriptor(proto, name);
    if (!d || !d.get) return;
    Object.defineProperty(proto, name, { ...d, get: new Proxy(d.get, { apply: () => value }) });
  };

  // --- GPU ---
  const VENDOR = 'Google Inc. (Intel)';
  const RENDERER = 'ANGLE (Intel, Intel(R) UHD Graphics 620 (0x00005917) Direct3D11 vs_5_0 ps_5_0, D3D11)';
  const UNMASKED_VENDOR_WEBGL = 0x9245;
  const UNMASKED_RENDERER_WEBGL = 0x9246;

  for (const ctx of [self.WebGLRenderingContext, self.WebGL2RenderingContext]) {
    if (!ctx) continue;
    const proto = ctx.prototype;
    proto.getParameter = new Proxy(proto.getParameter, {
      apply(target, thisArg, args) {
        if (args[0] === UNMASKED_VENDOR_WEBGL) return VENDOR;
        if (args[0] === UNMASKED_RENDERER_WEBGL) return RENDERER;
        return Reflect.apply(target, thisArg, args);
      },
    });
  }

  // WebGPU: navigator.gpu.requestAdapter() -> adapter.info.{vendor, architecture, device, description}
  if (self.GPUAdapterInfo) {
    const gpu = { vendor: 'intel', architecture: 'gen-9', device: '', description: '' };
    for (const [name, value] of Object.entries(gpu)) fixGetter(GPUAdapterInfo.prototype, name, value);
  }

  // --- Screen --- (Windows 11 taskbar is 48 px, so the available height is 1032)
  if (self.Screen) {
    const scr = { width: 1920, height: 1080, availWidth: 1920, availHeight: 1032,
                  availLeft: 0, availTop: 0, colorDepth: 24, pixelDepth: 24 };
    for (const [name, value] of Object.entries(scr)) fixGetter(Screen.prototype, name, value);
  }

  // --- CPU / memory --- (8 logical cores and 8 GB are the most common values)
  if (self.Navigator) {
    fixGetter(Navigator.prototype, 'hardwareConcurrency', 8);
    fixGetter(Navigator.prototype, 'deviceMemory', 8);
  }
})();
