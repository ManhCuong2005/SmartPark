export type Lot = {
  id: string;
  name: string;
  area: string;
  car_rate: number;
  motorcycle_rate: number;
};

export type Message = { role: "user" | "model"; text: string };

const normalize = (text: string) => text.toLowerCase().normalize("NFD")
  .replace(/\p{M}/gu, "").replace(/đ/g, "d").trim().replace(/\s+/g, " ");

const has = (text: string, phrase: string) => Boolean(phrase) &&
  ` ${text.replace(/[^a-z0-9]+/g, " ")} `.includes(
    ` ${phrase.replace(/[^a-z0-9]+/g, " ").trim()} `,
  );

export function lookup(messages: Message[], lots: Lot[], now: Date) {
  const question = normalize(messages.at(-1)!.text);
  const answer = (reply: string) => ({ intent: "answer", reply });
  if (!lots.length) return answer("Hiện chưa có bãi đang hoạt động trong SmartPark.");
  const showLots = (matches: Lot[]) => matches.slice(0, 8).map(
    ({ name, area }) => area ? `• ${name} (${area})` : `• ${name}`,
  ).join("\n");
  const findLots = (text: string) => lots.filter(({ name }) => {
    const fullName = normalize(name);
    const shortName = fullName.replace(/^(?:\[demo\]\s*)?smartpark\s+/, "");
    return has(text, fullName) || has(text, shortName);
  });

  if (/^(xin chao|chao( ban)?|hello|hi|alo)[!?. ]*$/.test(question)) {
    return answer("Chào bạn! Bạn muốn xem số chỗ trống, giá gửi xe hay tìm bãi ở khu vực nào?");
  }
  if (/^(thanh toan the nao|cach thanh toan)[?! .]*$/.test(question)) {
    return answer("Khi xác nhận đặt chỗ, bạn có thể dùng số dư gửi xe hoặc QR payOS. Bạn cũng có thể chọn trả khi xe ra nếu số dư lớn hơn 100.000 đ.");
  }

  let matches = findLots(question);
  let previousQuestion = "";
  if (!matches.length &&
      /^(hom nay|ngay mai|mai |ngay kia|ngay mot|bay gio|hien tai|tu |\d|o to|xe may|gia )/.test(question) &&
      !/\bbai\b/.test(question)) {
    const previous = messages.slice(0, -1).reverse().find((message) =>
      message.role === "user" &&
      findLots(normalize(message.text)).length
    );
    if (previous) {
      previousQuestion = normalize(previous.text);
      matches = findLots(previousQuestion);
    }
  }
  const inArea = (lot: Lot) => has(question, normalize(lot.area));
  const nearby = lots.filter(inArea);
  if (nearby.length) matches = matches.filter(inArea);
  if (matches.length !== 1) {
    const candidates = matches.length ? matches : nearby;
    const list = candidates.length
      ? `Bãi phù hợp:\n${showLots(candidates)}`
      : `Một số bãi đang hoạt động:\n${showLots(lots)}`;
    return answer(`${list}\nBạn muốn kiểm tra bãi nào? Gửi tên bãi và khu vực nếu tên bị trùng.`.slice(0, 1000));
  }

  const lot = matches[0];
  const vehicle = /\b(o to|xe hoi|xe may)\b/.test(question) ? question : previousQuestion;
  const car = /\b(o to|xe hoi)\b/.test(vehicle);
  const motorcycle = /\bxe may\b/.test(vehicle);
  const kind = car === motorcycle ? "any" : car ? "car" : "motorcycle";
  if (/\b(gia|bao nhieu tien|phi gui|tien gui)\b/.test(question)) {
    const rate = (amount: number) => `${amount.toLocaleString("vi-VN")} đ/giờ`;
    const prices = [
      kind !== "motorcycle" ? `ô tô ${rate(lot.car_rate)}` : null,
      kind !== "car" ? `xe máy ${rate(lot.motorcycle_rate)}` : null,
    ].filter(Boolean);
    return answer(`Giá gửi xe tại ${lot.name}: ${prices.join(", ")}.`);
  }

  const wantsBooking = /^dat |\b(dat cho|dat lich|muon dat|giu cho)\b/;
  const booking = !/\bkhong (can |muon )?dat\b/.test(question) &&
    (wantsBooking.test(question) || wantsBooking.test(previousQuestion));
  const times = [...question.matchAll(/\b(\d{1,2})(?:h(\d{2})?|:(\d{2})| gio(?: (\d{2}))?)\b/g)];
  const dates = [...question.matchAll(/\b(\d{4}-\d{2}-\d{2}|hom nay|ngay mai|ngay kia|ngay mot|mai)\b/g)];
  const date = dates[0]?.[0];
  const explicitTime = times.length || date ||
    /\d{1,2}\/\d{1,2}|\b(luc|tu|den|vao|sau|truoc) \d|\b(sang nay|chieu nay|toi nay|dem nay|tuan sau|thang sau|thu ([2-7]|hai|ba|tu|nam|sau|bay)|chu nhat)\b/.test(question);
  const askWhen = () => answer(booking
    ? `Bạn muốn đặt ở ${lot.name} lúc nào? Gửi cả giờ vào và giờ ra, ví dụ “ngày mai 08:00 đến 10:00”.`
    : `Bạn muốn xem ${lot.name} lúc nào? Gửi “bây giờ” hoặc ví dụ “ngày mai 08:00 đến 10:00”.`);
  if (!explicitTime && !booking) return { intent: "availability", lot: lots.indexOf(lot), kind };

  // Use explicit 24-hour times on one date and ask when a period is ambiguous.
  if (times.length !== 2 || dates.length !== 1 || !date ||
      /\b(sang|trua|chieu|toi|dem|hom sau|ngay sau)\b/.test(
        question.replace(/\btoi (muon|can|gui|hoi)\b/g, ""),
      )) {
    return askWhen();
  }
  const dayOffset = date === "ngay kia" || date === "ngay mot" ? 2 : date === "hom nay" ? 0 : 1;
  const day = /^\d/.test(date) ? date
    : new Date(now.getTime() + 7 * 3600_000 + dayOffset * 86400_000).toISOString().slice(0, 10);
  const time = (match: RegExpMatchArray) =>
    `${day}T${match[1].padStart(2, "0")}:${match[2] ?? match[3] ?? match[4] ?? "00"}`;
  return {
    intent: booking ? "booking" : "availability",
    lot: lots.indexOf(lot),
    kind,
    start: time(times[0]),
    end: time(times[1]),
  };
}
