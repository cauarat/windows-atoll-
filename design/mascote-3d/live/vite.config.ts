// The island of the download page (windows/site), with one line of BotEngine
// replaced: the body is drawn by mochi3d.ts. Everything else is the app's.
//   cd windows && npx vite --config ../design/mascote-3d/live/vite.config.ts
import { resolve } from "node:path";
import site from "../../../windows/site/vite.config";

const HERE = __dirname, WIN = resolve(HERE, "../../../windows"), base = site as any;
const in3D = {
  name: "mascot-3d", enforce: "pre" as const,
  transform(code: string, id: string) {
    // The Windows approval card leaves these three out of the catalogue today; say them in the page's language.
    if (id.endsWith("/src/views/views.ts")) return code.replace('State.focusTask, "needs permission"', 'State.focusTask, t("needs permission")').replace('btn("Deny"', 'btn(t("Deny")').replace('btn("Allow"', 'btn(t("Allow")');
    if (!id.endsWith("/src/mochi/engine.ts")) return null;
    const at = "  draw(x: CanvasRenderingContext2D, W: number, H: number) {\n    const R = W * 0.3;";
    if (code.split(at).length !== 2) throw new Error("BotEngine.draw moved: update live/vite.config.ts");
    return `import { draw3D } from ${JSON.stringify(resolve(HERE, "mochi3d.ts"))};\n` + code.replace(at, `  draw(x: CanvasRenderingContext2D, W: number, H: number) {
    if (draw3D(this, x, W, H)) {
      const R3 = W * 0.3, cx3 = W / 2 + this.ox * R3, cy3 = H / 2 + this.particleOverhang / 2 + this.oy * R3 + R3 * 0.06;
      if (this.badge && this.badgeS > 0.01 && this.morph < 0.25) this.drawBadge(x, this.badge, R3, cx3, cy3);
      this.drawParticles(x, R3, cx3, cy3);
      return;
    }
    const R = W * 0.3;`);
  },
};
export default {
  ...base, root: HERE, plugins: [in3D, base.plugins[0]],
  server: { port: 1437, strictPort: true, fs: { allow: [resolve(HERE, "../../..")] } },
  build: { ...base.build, outDir: resolve(HERE, "dist"), rollupOptions: { input: { ilha: resolve(HERE, "ilha.html"), bicho: resolve(HERE, "bicho.html") } } },
};
