// Synthetic RFC 6238 SHA1/8-digit/30-second URI, independently encoded by OpenCV QRCodeEncoder 5.0.0.
// The test uses the production Core decoder, not this independent encoder or verifier.
const QR_PNG = 'iVBORw0KGgoAAAANSUhEUgAAASYAAAEmCAAAAADqr2IGAAAW8ElEQVR4Ae3BQY7sSoIDQef9D+0DrggEBIXqz+tdmkV+7iI/d5Gfu8jPXeTnLvJzF/m5i/zcRX7uIj93kZ+7yM9d5Ocu8nMX+bmL/NxFfu4iP3eRn7vIz13k5y7ycxf5uYv83EV+7iI/d5Gfu8jPXeTnLvJzF/m5i/zcRX7uIj93kZ+7yM9d5C58JRVKKpRUKHkW3sgpPJMKX8ld5C58JRVKKpRUKHkW3sgpPJMKX8ld5C58JRVKKpRUKHkW3sgpPJMKX8ld5C58JRVKKpRUKHkW3sgpPJMKX8ld5C58JRVKKpRUKHkW3sgpPJMKX8ld5C58JRVKKpRUKHkW3sgpPJMKX8ld5C6UvAklE97IKZRMeCYVRiqUVCh5E0ruIneh5E0omfBGTqFkwjOpMFKhpELJm1ByF7kLJW9CyYQ3cgolE55JhZEKJRVK3oSSu8hdKHkTSia8kVMomfBMKoxUKKlQ8iaU3EXuQsmbUDLhjZxCyYRnUmGkQkmFkjeh5C5yF0rehJIJb+QUSiY8kwojFUoqlLwJJXeRu1BS4SQVSiqcZELJhJIKJW/CyLNQUuEkFUruInehpMJJKpRUOMmEkgklFUrehJFnoaTCSSqU3EXuQkmFk1QoqXCSCSUTSiqUvAkjz0JJhZNUKLmL3IWSCiepUFLhJBNKJpRUKHkTRp6FkgonqVByF7kLJRVOUqGkwkkmlEwoqVDyJow8CyUVTlKh5C5yF0oqnKRCSYWTTCiZUFKh5E0YeRZKKpykQsld5C6UVDhJhZIKJ6lwkgojE05SoaTCyISSCiepUHIXuQslFU5SoaTCSSqcpMLIhJNUKKkwMqGkwkkqlNxF7kJJhZNUKKlwkgonqTAy4SQVSiqMTCipcJIKJXeRu1BS4SQVSiqcpMJJKoxMOEmFkgojE0oqnKRCyV3kLpRUOEmFkgonqXCSCiMTTlKhpMLIhJIKJ6lQche5CyUVTlKhpMJJKpykwsiEk1QoqTAyoaTCSSqU3EXuQkmFk1QoqVAyYWRCSYWTVCipMFKhpEJJhZIKJ6lQche5CyUVTlKhpELJhJEJJRVOUqGkwkiFkgolFUoqnKRCyV3kLpRUOEmFkgolE0YmlFQ4SYWSCiMVSiqUVCipcJIKJXeRu1BS4SQVSiqUTBiZUFLhJBVKKoxUKKlQUqGkwkkqlNxF7kJJhZNUKKlQMmFkQkmFk1QoqTBSoaRCSYWSCiepUHIXuQslFU5SoaRCyYSRCSUVTlKhpMJIhZIKJRVKKpykQsld5C6UvAklpzBSoeRZeCanMHIKJW9CyV3kLpS8CSWnMFKh5Fl4Jqcwcgolb0LJXeQulLwJJacwUqHkWXgmpzByCiVvQsld5C6UvAklpzBSoeRZeCanMHIKJW9CyV3kLpS8CSWnMFKh5Fl4Jqcwcgolb0LJXeQulLwJJacwUqHkWXgmpzByCiVvQsld5C58JRVKKpRUKKlQUqGkQkmFkgolFUoqlFQoqfCV3EXuwldSoaRCSYWSCiUVSiqUVCipUFKhpEJJhZIKX8ld5C58JRVKKpRUKKlQUqGkQkmFkgolFUoqlFQoqfCV3EXuwldSoaRCSYWSCiUVSiqUVCipUFKhpEJJhZIKX8ld5C58JRVKKpRUKKlQUqGkQkmFkgolFUoqlFQoqfCV3EXuwldSoaRCSYWSCiUVSiqUVCipUFKhpEJJhZIKX8ld5H8rlFQoqVBSYaRCyV04yb8X+d8KJRVKKpRUGKlQchdO8u9F/rdCSYWSCiUVRiqU3IWT/HuR/61QUqGkQkmFkQold+Ek/17kfyuUVCipUFJhpELJXTjJvxf53wolFUoqlFQYqVByF07y70XuwjOZUFKhpMJJKoxUGHkWnkmFkQknqVByF7kLz2RCSYWSCiepMFJh5Fl4JhVGJpykQsld5C48kwklFUoqnKTCSIWRZ+GZVBiZcJIKJXeRu/BMJpRUKKlwkgojFUaehWdSYWTCSSqU3EXuwjOZUFKhpMJJKoxUGHkWnkmFkQknqVByF7kLz2RCSYWSCiepMFJh5Fl4JhVGJpykQsld5G9CSYWRZ6GkQsmz8EbehJO8CSVfRf4mlFQYeRZKKpQ8C2/kTTjJm1DyVeRvQkmFkWehpELJs/BG3oSTvAklX0X+JpRUGHkWSiqUPAtv5E04yZtQ8lXkb0JJhZFnoaRCybPwRt6Ek7wJJV9F/iaUVBh5FkoqlDwLb+RNOMmbUPJV5KtQMuGZVCipMHIKI6dQUuEkE0omlPx/Rb4KJROeSYWSCiOnMHIKJRVOMqFkQsn/V+SrUDLhmVQoqTByCiOnUFLhJBNKJpT8f0W+CiUTnkmFkgojpzByCiUVTjKhZELJ/1fkq1Ay4ZlUKKkwcgojp1BS4SQTSiaU/H9FvgolE55JhZIKI6cwcgolFU4yoWRCyf9X5C6UTCipUDKhpELJhGdyCiUVSiqc5BRGKpzkq8hdKJlQUqFkQkmFkgnP5BRKKpRUOMkpjFQ4yVeRu1AyoaRCyYSSCiUTnskplFQoqXCSUxipcJKvInehZEJJhZIJJRVKJjyTUyipUFLhJKcwUuEkX0XuQsmEkgolE0oqlEx4JqdQUqGkwklOYaTCSb6K3IWSCSUVSiaUVCiZ8ExOoaRCSYWTnMJIhZN8FfkqjEwYqXCSCndyCiMVSiqUVCipUDLhmdxFvgojE0YqnKTCnZzCSIWSCiUVSiqUTHgmd5GvwsiEkQonqXAnpzBSoaRCSYWSCiUTnsld5KswMmGkwkkq3MkpjFQoqVBSoaRCyYRnchf5KoxMGKlwkgp3cgojFUoqlFQoqVAy4ZncRb4KIxNGKpykwp2cwkiFkgolFUoqlEx4JneRu1ByCiMVRiaMTBiZUDLhTiacpEJJhZK7yF0oOYWRCiMTRiaMTCiZcCcTTlKhpELJXeQulJzCSIWRCSMTRiaUTLiTCSepUFKh5C5yF0pOYaTCyISRCSMTSibcyYSTVCipUHIXuQslpzBSYWTCyISRCSUT7mTCSSqUVCi5i9yFklMYqTAyYWTCyISSCXcy4SQVSiqU3EX+JoxMGJkw8iyUVBipUDKhpEJJhZIJIxVGvor8TRiZMDJh5FkoqTBSoWRCSYWSCiUTRiqMfBX5mzAyYWTCyLNQUmGkQsmEkgolFUomjFQY+SryN2FkwsiEkWehpMJIhZIJJRVKKpRMGKkw8lXkb8LIhJEJI89CSYWRCiUTSiqUVCiZMFJh5KvI34SRCSMTRp6FkgojFUomlFQoqVAyYaTCyFeRr8JIhZEJJRNKTmHkFEYqlJzCyISSCiUVRu4iX4WRCiMTSiaUnMLIKYxUKDmFkQklFUoqjNxFvgojFUYmlEwoOYWRUxipUHIKIxNKKpRUGLmLfBVGKoxMKJlQcgojpzBSoeQURiaUVCipMHIX+SqMVBiZUDKh5BRGTmGkQskpjEwoqVBSYeQu8lUYqTAyoWRCySmMnMJIhZJTGJlQUqGkwshd5L8Lz6RCyYSRCSUTRiqMPAsjE57JV5H/LjyTCiUTRiaUTBipMPIsjEx4Jl9F/rvwTCqUTBiZUDJhpMLIszAy4Zl8FfnvwjOpUDJhZELJhJEKI8/CyIRn8lXkvwvPpELJhJEJJRNGKow8CyMTnslXkf8uPJMKJRNGJpRMGKkw8iyMTHgmX0XuwjN5FkbehJIKIxVKKpRUGKlQUmHkTSi5i9yFZ/IsjLwJJRVGKpRUKKkwUqGkwsibUHIXuQvP5FkYeRNKKoxUKKlQUmGkQkmFkTeh5C5yF57JszDyJpRUGKlQUqGkwkiFkgojb0LJXeQuPJNnYeRNKKkwUqGkQkmFkQolFUbehJK7yF14Js/CyJtQUmGkQkmFkgojFUoqjLwJJXeRr0LJszDyVRg5hZIKJRNKKoxUKKnwRu4iX4WSZ2HkqzByCiUVSiaUVBipUFLhjdxFvgolz8LIV2HkFEoqlEwoqTBSoaTCG7mLfBVKnoWRr8LIKZRUKJlQUmGkQkmFN3IX+SqUPAsjX4WRUyipUDKhpMJIhZIKb+Qu8lUoeRZGvgojp1BSoWRCSYWRCiUV3shd5C6cpMLIhGfyJoxUKKkwMqGkQkmFkgolE0q+ityFk1QYmfBM3oSRCiUVRiaUVCipUFKhZELJV5G7cJIKIxOeyZswUqGkwsiEkgolFUoqlEwo+SpyF05SYWTCM3kTRiqUVBiZUFKhpEJJhZIJJV9F7sJJKoxMeCZvwkiFkgojE0oqlFQoqVAyoeSryF04SYWRCc/kTRipUFJhZEJJhZIKJRVKJpR8FbkLIxNKKoxUGDmFk1QYeRZOUqHk34vchZEJJRVGKoycwkkqjDwLJ6lQ8u9F7sLIhJIKIxVGTuEkFUaehZNUKPn3IndhZEJJhZEKI6dwkgojz8JJKpT8e5G7MDKhpMJIhZFTOEmFkWfhJBVK/r3IXRiZUFJhpMLIKZykwsizcJIKJf9e5L8IJafwTCaUTCiZMFKh5BRKKoxUKJkw8lXkvwglp/BMJpRMKJkwUqHkFEoqjFQomTDyVeS/CCWn8EwmlEwomTBSoeQUSiqMVCiZMPJV5L8IJafwTCaUTCiZMFKh5BRKKoxUKJkw8lXkvwglp/BMJpRMKJkwUqHkFEoqjFQomTDyVeS/CCWn8EwmlEwomTBSoeQUSiqMVCiZMPJV5C6MVCip8EwqlEwomVByCiUTSiqUnMJJKoz8TeQujFQoqfBMKpRMKJlQcgolE0oqlJzCSSqM/E3kLoxUKKnwTCqUTCiZUHIKJRNKKpScwkkqjPxN5C6MVCip8EwqlEwomVByCiUTSiqUnMJJKoz8TeQujFQoqfBMKpRMKJlQcgolE0oqlJzCSSqM/E3kLoxUKKnwTCqUTCiZUHIKJRNKKpScwkkqjPxN5N8LJRPeyISSCiUTSiqUVBg5hZIKJX8T+fdCyYQ3MqGkQsmEkgolFUZOoaRCyd9E/r1QMuGNTCipUDKhpEJJhZFTKKlQ8jeRfy+UTHgjE0oqlEwoqVBSYeQUSiqU/E3k3wslE97IhJIKJRNKKpRUGDmFkgolfxP590LJhDcyoaRCyYSSCiUVRk6hpELJ30T+JoxMOMmEkgon+SqMVDhJhZIKb+Qu8jdhZMJJJpRUOMlXYaTCSSqUVHgjd5G/CSMTTjKhpMJJvgojFU5SoaTCG7mL/E0YmXCSCSUVTvJVGKlwkgolFd7IXeRvwsiEk0woqXCSr8JIhZNUKKnwRu4ifxNGJpxkQkmFk3wVRiqcpEJJhTdyF/kqPJMJJRVOMuEkE0YqnKTCSSqUVDhJhZK7yFfhmUwoqXCSCSeZMFLhJBVOUqGkwkkqlNxFvgrPZEJJhZNMOMmEkQonqXCSCiUVTlKh5C7yVXgmE0oqnGTCSSaMVDhJhZNUKKlwkgold5GvwjOZUFLhJBNOMmGkwkkqnKRCSYWTVCi5i3wVnsmEkgonmXCSCSMVTlLhJBVKKpykQsld5KswMuGNTDjJs/BMKpRUKJlwkgolFUq+inwVRia8kQkneRaeSYWSCiUTTlKhpELJV5GvwsiENzLhJM/CM6lQUqFkwkkqlFQo+SryVRiZ8EYmnORZeCYVSiqUTDhJhZIKJV9FvgojE97IhJM8C8+kQkmFkgknqVBSoeSryFdhZMIbmXCSZ+GZVCipUDLhJBVKKpR8FbkLJacwMqGkQkmFkgklE0omnGRCyYSSN6Hkq8hdKDmFkQklFUoqlEwomVAy4SQTSiaUvAklX0XuQskpjEwoqVBSoWRCyYSSCSeZUDKh5E0o+SpyF0pOYWRCSYWSCiUTSiaUTDjJhJIJJW9CyVeRu1ByCiMTSiqUVCiZUDKhZMJJJpRMKHkTSr6K3IWSUxiZUFKhpELJhJIJJRNOMqFkQsmbUPJV5C6MnMLIs1BS4SQVRk6h5E34SiqU3EXuwsgpjDwLJRVOUmHkFErehK+kQsld5C6MnMLIs1BS4SQVRk6h5E34SiqU3EXuwsgpjDwLJRVOUmHkFErehK+kQsld5C6MnMLIs1BS4SQVRk6h5E34SiqU3EXuwsgpjDwLJRVOUmHkFErehK+kQsld5N8LJ6lQUmHkFEZOoaRCSYWSUzhJhZK7yL8XTlKhpMLIKYycQkmFkgolp3CSCiV3kX8vnKRCSYWRUxg5hZIKJRVKTuEkFUruIv9eOEmFkgojpzByCiUVSiqUnMJJKpTcRf69cJIKJRVGTmHkFEoqlFQoOYWTVCi5i/x74SQVSiqMnMLIKZRUKKlQcgonqVByF7kLX8mEkgojFUYmlEwYeRNKKpRUGKkwche5C1/JhJIKIxVGJpRMGHkTSiqUVBipMHIXuQtfyYSSCiMVRiaUTBh5E0oqlFQYqTByF7kLX8mEkgojFUYmlEwYeRNKKpRUGKkwche5C1/JhJIKIxVGJpRMGHkTSiqUVBipMHIXuQtfyYSSCiMVRiaUTBh5E0oqlFQYqTByF7kLJW9CySmUVCg5hTcyoeQURk5hpELJV5G7UPImlJxCSYWSU3gjE0pOYeQURiqUfBW5CyVvQskplFQoOYU3MqHkFEZOYaRCyVeRu1DyJpScQkmFklN4IxNKTmHkFEYqlHwVuQslb0LJKZRUKDmFNzKh5BRGTmGkQslXkbtQ8iaUnEJJhZJTeCMTSk5h5BRGKpR8FbkLJRVOUqFkQkmFkmdh5C6UnMIb+e8id6GkwkkqlEwoqVDyLIzchZJTeCP/XeQulFQ4SYWSCSUVSp6FkbtQcgpv5L+L3IWSCiepUDKhpELJszByF0pO4Y38d5G7UFLhJBVKJpRUKHkWRu5CySm8kf8uchdKKpykQsmEkgolz8LIXSg5hTfy30XuQkmFk1QoqVByCiUVSiqUnMJJTqFkwjOpUPI3kbtQUuEkFUoqlJxCSYWSCiWncJJTKJnwTCqU/E3kLpRUOEmFkgolp1BSoaRCySmc5BRKJjyTCiV/E7kLJRVOUqGkQskplFQoqVByCic5hZIJz6RCyd9E7kJJhZNUKKlQcgolFUoqlJzCSU6hZMIzqVDyN5G7UFLhJBVKKpScQkmFkgolp3CSUyiZ8EwqlPxN5C6UVDhJhZIKJRNKKoxMKHkTSiqcZMIb+ZvIXSipcJIKJRVKJpRUGJlQ8iaUVDjJhDfyN5G7UFLhJBVKKpRMKKkwMqHkTSipcJIJb+RvInehpMJJKpRUKJlQUmFkQsmbUFLhJBPeyN9E7kJJhZNUKKlQMqGkwsiEkjehpMJJJryRv4nchZIKJ6lQUqFkQkmFkQklb0JJhZNMeCN/E7kLJW9CSYWRUzjJhJIKJadwkmehpMLI30TuQsmbUFJh5BROMqGkQskpnORZKKkw8jeRu1DyJpRUGDmFk0woqVByCid5FkoqjPxN5C6UvAklFUZO4SQTSiqUnMJJnoWSCiN/E7kLJW9CSYWRUzjJhJIKJadwkmehpMLI30TuQsmbUFJh5BROMqGkQskpnORZKKkw8jeRu/CVVBg5hZIKJRVOUmHkFEomlFQomXCSu8hd+EoqjJxCSYWSCiepMHIKJRNKKpRMOMld5C58JRVGTqGkQkmFk1QYOYWSCSUVSiac5C5yF76SCiOnUFKhpMJJKoycQsmEkgolE05yF7kLX0mFkVMoqVBS4SQVRk6hZEJJhZIJJ7mL3IWvpMLIKZRUKKlwkgojp1AyoaRCyYST3EV+7iI/d5Gfu8jPXeTnLvJzF/m5i/zcRX7uIj93kZ+7yM9d5Ocu8nMX+bmL/NxFfu4iP3eRn7vIz13k5y7ycxf5uYv83EV+7iI/d5Gfu8jPXeTnLvJzF/m5i/zcRX7uIj93kZ+7yM/d/wHXrISI6k391gAAAABJRU5ErkJggg==';

import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createInterface } from 'node:readline';
import { AutofillBroker } from '../../../../extensions/chrome/broker.mjs';
import { EncryptedConnection } from '../../../../extensions/chrome/crypto/connection.mjs';
import { openNoise } from '../../../../extensions/chrome/crypto/noise.mjs';

const NOW = 59_000;
const EXPECTED_CODE = '94287082'; // Independent RFC 6238 SHA1 vector, time = 59 seconds.
Date.now = () => NOW;
const input = createInterface({ input: process.stdin })[Symbol.asyncIterator]();
async function exchange(command) {
  // Only fixture commands and encrypted native frames cross this anonymous pipe.
  process.stdout.write(JSON.stringify(command) + '\n');
  const line = await input.next();
  assert.ok(!line.done, 'Core closed the fixture pipe');
  const reply = JSON.parse(line.value);
  assert.ok(Array.isArray(reply.frames), 'Core must return native frames');
  return reply;
}

const wasm = new URL('../../../../extensions/chrome/crypto/noise.wasm', import.meta.url);
globalThis.fetch = async url => {
  assert.ok(String(url) === wasm.href, 'Only the packaged Noise WASM may be loaded');
  return new Response(await readFile(wasm));
};

function crc32(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}
function captureFixture() {
  const png = Buffer.from(QR_PNG, 'base64');
  assert.ok(png.subarray(-8, -4).toString('ascii') === 'IEND', 'Fixture must end in a PNG IEND chunk');
  // A valid private ancillary chunk exercises three 32-KiB uploads without altering QR pixels.
  const padding = Buffer.alloc(70_000);
  const type = Buffer.from('fiXt', 'ascii');
  const chunk = Buffer.alloc(padding.length + 12);
  chunk.writeUInt32BE(padding.length);
  type.copy(chunk, 4);
  padding.copy(chunk, 8);
  chunk.writeUInt32BE(crc32(chunk.subarray(4, -4)), chunk.length - 4);
  const result = Buffer.concat([png.subarray(0, -12), chunk, png.subarray(-12)]);
  png.fill(0);
  padding.fill(0);
  chunk.fill(0);
  return result;
}

async function run() {
  const outgoing = [];
  const preserveIds = [];
  let broker, state, pumping;
  let pinWrites = 0, plainInvalidations = 0, released = 0, filled = 0, fillResults = 0;
  let readbackVerified = false, bitmapClosed = 0;
  const views = [];
  const uploads = [];
  const png = captureFixture();
  const width = png.readUInt32BE(16), height = png.readUInt32BE(20);
  assert.ok(Math.max(width, height) <= 2048 && png.length <= 2 * 1024 * 1024, 'Synthetic capture respects both budgets');
  assert.ok(Math.ceil(png.length / 32768) === 3, 'Synthetic capture exercises three chunks');
  // Node has no Chrome bitmap API. Only that atomic image capability is replaced.
  // Core's production PNG and QR decoders still authenticate and decode the real fixture pixels.
  globalThis.createImageBitmap = async () => ({ width, height, close() { bitmapClosed++; } });
  const privateKey = crypto.getRandomValues(new Uint8Array(32));
  const connection = new EncryptedConnection({
    noise: await openNoise(privateKey), identity: { privateKey, pin: null }, pair: true,
    send: frame => outgoing.push(frame),
    savePin: async () => { pinWrites++; },
    onState: next => { state = next; },
    onEvent: event => {
      if (event.type !== 'invalidate') return;
      if (event.preserveRequestId === undefined) plainInvalidations++;
      else preserveIds.push(event.preserveRequestId);
      broker?.invalidate(event.preserveRequestId);
    },
  });
  async function receive(reply) {
    if (reply.checks?.readbackVerified === true) {
      assert.ok(reply.checks.saveStages === true && reply.checks.vectorMatches === true, 'Core must verify each save stage and the independent vector');
      readbackVerified = true;
    }
    for (const frame of reply.frames) await connection.receive(frame);
  }
  async function pump() {
    if (pumping) return pumping;
    pumping = (async () => {
      while (outgoing.length) await receive(await exchange({ op: 'packet', frame: outgoing.shift() }));
    })();
    try { await pumping; }
    finally { pumping = undefined; }
  }
  async function transact(start) {
    const pending = start();
    await pump();
    return pending;
  }
  const adapter = {
    get state() { return state; },
    connect: async () => state,
    request: payload => transact(() => connection.request(payload)),
    webTotpBegin: payload => {
      uploads.push({ id: payload.requestId, count: payload.chunkCount, indices: [] });
      assert.ok(payload.totalBytes === png.length && payload.chunkCount === 3, 'Broker must declare the exact capture budget');
      return transact(() => connection.webTotpBegin(payload));
    },
    webTotpChunk: payload => {
      const upload = uploads.at(-1);
      assert.ok(payload.requestId === upload.id && payload.index === upload.indices.length, 'Broker chunks must be ordered and request-bound');
      const raw = Buffer.from(payload.data, 'base64url');
      assert.ok(raw.length > 0 && raw.length <= 32768, 'Broker chunks must respect the raw-byte limit');
      raw.fill(0);
      upload.indices.push(payload.index);
      return transact(() => connection.webTotpChunk(payload));
    },
    webTotpUnlock: payload => transact(() => connection.webTotpUnlock(payload)),
    awaitWebTotp: id => connection.awaitWebTotp(id).then(reply => {
      if (reply.type === 'webTotpReleased') released++;
      return reply;
    }),
    webTotpFillResult: async payload => {
      assert.ok(payload.filled === true && payload.requestId === uploads[0].id, 'Fill receipt belongs only to the verified first capture');
      fillResults++;
      connection.webTotpFillResult(payload);
      await pump();
    },
    cancel: async id => { connection.cancel(id); },
  };
  const origin = 'https://example.com';
  const frame = { url: `${origin}/security/2fa`, documentId: 'fixture-document', documentLifecycle: 'active' };
  const context = { tabId: 7, frameId: 0, documentId: frame.documentId, topDocumentId: frame.documentId,
    frameOrigin: origin, topOrigin: origin };
  let saved;
  const savedView = new Promise(resolve => { saved = resolve; });
  broker = new AutofillBroker({
    runtime: { id: 'fixture-extension' },
    webNavigation: { getFrame: async () => frame },
    tabs: {
      get: async () => ({ active: true, windowId: 3 }),
      captureVisibleTab: async (windowId, options) => {
        assert.ok(windowId === 3 && options.format === 'png', 'Capture uses the original visible browser window');
        return `data:image/png;base64,${png.toString('base64')}`;
      },
      sendMessage: async (tabId, message, target) => {
        assert.ok(tabId === context.tabId && target.documentId === frame.documentId, 'Fill must remain in the original document');
        assert.ok(message.action === 'document', 'Only document messages may reach the target frame');
        if (message.op === 'attest') {
          return { origin, url: frame.url, documentId: frame.documentId, frameId: context.frameId };
        }
        assert.ok(message.op === 'fillWebTotp', 'Only the dedicated fill port may receive a code');
        assert.ok(readbackVerified && released === 1, 'No fill may occur before authenticated readback and release');
        assert.ok(message.code === EXPECTED_CODE, 'Released code must match the independent RFC vector');
        filled++;
        return { filled: true };
      },
    },
  }, adapter, { onWebTotp: view => { views.push(view); if (view.status === 'webTotpSaved') saved(view); } });

  try {
    connection.start();
    await pump();
    assert.ok(state?.status === 'pairing' && pinWrites === 0, 'Real Noise pairing requires native approval');
    await receive(await exchange({ op: 'approve' }));
    await pump();
    assert.ok(state?.status === 'ready' && pinWrites === 1, 'Real Noise pairing must finish its acknowledgement');

    // This ordinary grant is created through the production encrypted port, outside broker caches.
    // Its later rejection therefore proves Core revocation, not a broker-generated cancellation.
    const ordinary = { type: 'query', requestId: 'AQEBAQEBAQEBAQEBAQEBAQ', context,
      intent: 'fill', fieldSet: 'password', search: 'Synthetic login' };
    const grant = await adapter.request(ordinary);
    assert.ok(grant.type === 'candidates' && grant.items?.length === 1, 'Core must create an ordinary query grant');
    assert.ok(grant.items[0].hasTotp === false, 'Source fixture must initially have no TOTP');
    const staleRelease = { type: 'release', requestId: ordinary.requestId, context,
      intent: 'fill', fieldSet: 'password', entryToken: grant.items[0].entryToken };

    const target = { tabId: context.tabId, frameId: 0, documentId: frame.documentId };
    const pending = await broker.beginWebTotp(target, 'first-capture');
    assert.ok(pending.status === 'webTotpPending', 'Encrypted QR upload must reach the main-window confirmation');
    assert.ok(uploads[0].indices.length === 3 && filled === 0 && released === 0 && fillResults === 0, 'Upload alone must not release or fill');
    await receive(await exchange({ op: 'confirm_bind' }));
    await savedView;
    await pump();
    await new Promise(resolve => setImmediate(resolve));
    assert.ok(readbackVerified && views.at(-1)?.filled === true && filled === 1 && fillResults === 1, 'Authenticated save must finish with one original-document fill');
    assert.ok(preserveIds.length === 1 && preserveIds[0] === uploads[0].id, 'Save must preserve only its original web binding');
    assert.ok(plainInvalidations === 0, 'The successful continuation must not be an ordinary invalidate');
    const stale = await adapter.request(staleRelease);
    assert.ok(stale.type === 'error' && !Object.hasOwn(stale, 'fields'), 'Core must reject the old ordinary grant after authenticated save');

    readbackVerified = false;
    const next = await broker.beginWebTotp(target, 'second-capture');
    assert.ok(next.status === 'webTotpPending' && uploads[1].indices.length === 3, 'Second real capture must reach confirmation');
    await receive(await exchange({ op: 'lock' }));
    await pump();
    await new Promise(resolve => setImmediate(resolve));
    assert.ok(plainInvalidations === 1 && preserveIds.length === 1, 'Lock must revoke every binding without preservation');
    assert.ok(views.at(-1)?.status === 'cancelled' && released === 1 && filled === 1 && fillResults === 1, 'Locked second capture must never release or fill');
    assert.ok(bitmapClosed === 2, 'Both capture bitmaps must be released');
    process.stdout.write(JSON.stringify({ op: 'done' }) + '\n');
  } finally {
    broker.invalidate();
    connection.close();
    png.fill(0);
    privateKey.fill(0);
    delete globalThis.createImageBitmap;
  }
}

const timeout = setTimeout(() => {
  console.error('webTotpInterop', false);
  process.exit(1);
}, 15_000);
try {
  await run();
} catch {
  // Never print decrypted values, captured pixels, configuration, identifiers or assertion operands.
  console.error('webTotpInterop', false);
  process.exitCode = 1;
} finally {
  clearTimeout(timeout);
  process.stdin.destroy();
}
