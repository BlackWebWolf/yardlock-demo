import express from "express";
import ms from "ms";

const app = express();
const started = Date.now();

app.get("/healthz", (_req, res) => {
  res.json({ status: "ok", uptime: ms(Date.now() - started) });
});

app.get("/", (_req, res) => {
  res.send("Acme Shop storefront\n");
});

const port = Number(process.env.PORT ?? 3000);
app.listen(port, () => console.log(`web listening on :${port}`));
