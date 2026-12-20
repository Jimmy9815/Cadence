import { useEffect, useRef } from "react";

interface Spark {
  angle: number;
  distance: number;
  speed: number;
  gravity: number;
  lifetime: number;
  size: number;
  hue: number;
}

const DURATION = 2.2;
const FLIGHT = 0.72;

const SPARKS: Spark[] = Array.from({ length: 132 }, (_, i) => ({
  angle: (i * 2 * Math.PI) / 132,
  distance: Math.sqrt(0.05 + Math.random() * 0.95),
  speed: 4 + Math.random() * 1.3,
  gravity: 0.8 + Math.random() * 0.7,
  lifetime: 0.68 + Math.random() * 0.32,
  size: 1.1 + Math.random() * 1.25,
  hue: (0.065 + Math.random() * 0.07) * 360,
}));

export function GoldenWillow({ start }: { start: number }) {
  const canvasRef = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    let raf = 0;
    const render = (now: number) => {
      const elapsed = (now - start) / 1000;
      const rect = canvas.getBoundingClientRect();
      const dpr = window.devicePixelRatio || 1;
      const w = Math.max(1, Math.floor(rect.width));
      const h = Math.max(1, Math.floor(rect.height));
      if (canvas.width !== w * dpr || canvas.height !== h * dpr) {
        canvas.width = w * dpr;
        canvas.height = h * dpr;
      }
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, w, h);

      if (elapsed < 0 || elapsed >= DURATION) return;

      const radius = Math.min(w * 0.48, h * 0.33, 180);
      const center = { x: w / 2, y: Math.max(radius + 18, h * 0.31) };

      const dot = (x: number, y: number, r: number, color: string, alpha: number) => {
        ctx.save();
        ctx.globalAlpha = Math.max(0, Math.min(1, alpha));
        ctx.fillStyle = color;
        ctx.beginPath();
        ctx.arc(x, y, Math.max(0.4, r), 0, Math.PI * 2);
        ctx.fill();
        ctx.restore();
      };

      const glow = (x: number, y: number, r: number, alpha: number) => {
        const g = ctx.createRadialGradient(x, y, 0, x, y, r);
        g.addColorStop(0, `rgba(255, 145, 5, ${Math.max(0, alpha)})`);
        g.addColorStop(1, "rgba(255, 145, 5, 0)");
        ctx.fillStyle = g;
        ctx.fillRect(0, 0, w, h);
      };

      const rocket = (t: number) => {
        const p = t / FLIGHT;
        const rise = p * (1.64 - 0.64 * p);
        return {
          x: center.x + 3 * Math.sin(7 * p) * (1 - p),
          y: h - (h - center.y) * rise,
        };
      };

      const age = elapsed - FLIGHT;
      if (age < 0.34) {
        SPARKS.forEach((spark, i) => {
          const f = i / SPARKS.length;
          const time = elapsed - f * 0.34;
          if (time < 0 || time > FLIGHT) return;
          const p = rocket(time);
          dot(p.x, p.y, 2.8 - 2 * f, "rgb(255,145,5)", 1 - f);
          const ex = p.x + 12 * f * Math.sin(i * 17);
          const ey = p.y + 21 * f * spark.distance;
          dot(ex, ey, spark.size, `hsl(${spark.hue}, 94%, 60%)`, 1 - f);
        });
      }

      if (age < 0) {
        const head = rocket(elapsed);
        glow(head.x, head.y, 21, 0.9);
        dot(head.x, head.y, 5, "rgb(255,145,5)", 1);
        dot(head.x, head.y, 2.7, "#ffffff", 1);
        raf = requestAnimationFrame(render);
        return;
      }

      if (age < 0.18) {
        glow(center.x, center.y, 54, 0.9 - 5 * age);
      }

      const progress = age / (DURATION - FLIGHT);
      SPARKS.forEach((spark, i) => {
        if (progress >= spark.lifetime) return;
        const fade = Math.min(1, (spark.lifetime - progress) * 4);
        const dx = radius * spark.distance * Math.cos(spark.angle);
        const dy = radius * spark.distance * Math.sin(spark.angle);
        const point = (t: number) => {
          const exp = 1 - Math.exp(-spark.speed * t);
          return {
            x: center.x + dx * exp,
            y: center.y + dy * exp + radius * spark.gravity * t * t,
          };
        };
        const head = point(progress);
        const color = `hsl(${spark.hue}, 94%, 60%)`;

        ctx.save();
        ctx.beginPath();
        ctx.moveTo(head.x, head.y);
        let tailEnd = head;
        for (let j = 1; j <= 8; j++) {
          const pt = point(Math.max(0, progress - j * 0.0225));
          ctx.lineTo(pt.x, pt.y);
          tailEnd = pt;
          if (j % 3 === 0) dot(pt.x, pt.y, 1.2, color, fade * 0.75);
        }
        const grad = ctx.createLinearGradient(head.x, head.y, tailEnd.x, tailEnd.y);
        grad.addColorStop(0, `hsla(${spark.hue}, 94%, 60%, ${fade})`);
        grad.addColorStop(1, `hsla(${spark.hue}, 94%, 60%, 0)`);
        ctx.strokeStyle = grad;
        ctx.lineWidth = spark.size;
        ctx.stroke();
        ctx.restore();

        const twinkle = 0.72 + 0.28 * Math.sin(i * 67 + age * 24);
        dot(head.x, head.y, spark.size + 1.6, color, fade * 0.15);
        dot(head.x, head.y, spark.size, color, fade * twinkle);
      });

      raf = requestAnimationFrame(render);
    };

    raf = requestAnimationFrame(render);
    return () => cancelAnimationFrame(raf);
  }, [start]);

  return <canvas ref={canvasRef} className="pointer-events-none absolute inset-0 h-full w-full z-20" />;
}
