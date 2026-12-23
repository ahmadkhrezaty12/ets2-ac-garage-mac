// ETS2 game coordinates -> longitude/latitude, matching the TruckSim Maps tiles.
// Port of truckermudgeon/maps packages/libs/map/projections.ts (GPL-3.0):
// a spherical Lambert conformal conic with the parameters from def/climate.sii,
// plus the UK scale fix. x = game X, y = game Z.
(function (root) {
  const R = 6370997;
  const DEG = Math.PI / 180;
  const lengthOfDegree = (R * Math.PI) / 180;
  const lat1 = 37 * DEG, lat2 = 65 * DEG, lat0 = 50 * DEG, lon0 = 15 * DEG;
  const mapOffset = [16660, 4150];
  const mapFactor = [-0.000171570875, 0.0001729241463];

  const t = (phi) => Math.tan(Math.PI / 4 + phi / 2);
  const n = Math.log(Math.cos(lat1) / Math.cos(lat2)) / Math.log(t(lat2) / t(lat1));
  const F = (Math.cos(lat1) * Math.pow(t(lat1), n)) / n;
  const rho0 = (R * F) / Math.pow(t(lat0), n);

  function lccInverse(x, y) {
    const dy = rho0 - y;
    let rho = Math.sign(n) * Math.sqrt(x * x + dy * dy);
    const theta = Math.atan2(Math.sign(n) * x, Math.sign(n) * dy);
    const lat = 2 * Math.atan(Math.pow((R * F) / rho, 1 / n)) - Math.PI / 2;
    const lon = lon0 + theta / n;
    return [lon / DEG, lat / DEG];
  }

  function ets2ToLngLat(gx, gz) {
    let x = gx, y = gz;
    const sx = Math.floor(x / 4000);
    const sy = Math.floor(y / 4000);
    x -= mapOffset[0];
    y -= mapOffset[1];
    const isUk = sx <= -8 && sy <= -2 && !(sx === -8 && sy === -2);
    if (isUk) {
      x = (x + -31100 / 2) * 0.75;
      y = (y + -5500 / 2) * 0.75;
    }
    return lccInverse(x * mapFactor[1] * lengthOfDegree, y * mapFactor[0] * lengthOfDegree);
  }

  root.ets2ToLngLat = ets2ToLngLat;
  if (typeof module !== 'undefined') module.exports = { ets2ToLngLat };
})(typeof window !== 'undefined' ? window : globalThis);
