// lunar-javascript's astronomical terms use UTC+08. Civil days and double
// hours follow the user's local clock. Swift resolves historical time zones.
(function () {
    const stems = '甲乙丙丁戊己庚辛壬癸';
    const branches = '子丑寅卯辰巳午未申酉戌亥';
    function asSolar(parts) { return Solar.fromYmdHms(...parts); }
    function eight(solar) {
        const e = solar.getLunar().getEightChar();
        e.setSect(1);
        return e;
    }
    function pillars(local, beijing) {
        const terms = eight(asSolar(beijing)), civil = eight(asSolar(local));
        return {year: terms.getYear(), month: terms.getMonth(), day: civil.getDay(), hour: civil.getTime()};
    }
    function instant(solar) {
        return Date.UTC(solar.getYear(), solar.getMonth()-1, solar.getDay(), solar.getHour(), solar.getMinute(), solar.getSecond()) - 8*3600000;
    }
    function luckPeriod(birth, gender, nowMs) {
        const chart = eight(asSolar(birth));
        const yun = chart.getYun(gender === 'male' ? 1 : 0, 2);
        const start = yun.getStartSolar();
        if (nowMs < instant(start)) return {value:null, end:instant(start)};
        let step = Math.max(1, Math.floor(((new Date(nowMs+8*3600000)).getUTCFullYear()-start.getYear())/10)+1);
        while (nowMs < instant(start.nextYear((step-1)*10))) step--;
        while (nowMs >= instant(start.nextYear(step*10))) step++;
        const month = chart.getMonth();
        let base = 0;
        while (base < 60 && stems[base%10]+branches[base%12] !== month) base++;
        if (base === 60) throw Error('月柱无法映射到六十甲子');
        const idx = (base + (yun.isForward()?1:-1)*step + 6000)%60;
        return {value:stems[idx%10]+branches[idx%12], end:instant(start.nextYear(step*10))};
    }
    globalThis.Guiguical = {
        natal: pillars,
        convert(year,month,day,leap) {
            const s = Lunar.fromYmd(year,leap ? -month : month,day).getSolar();
            return [s.getYear(),s.getMonth(),s.getDay()];
        },
        calculate(birthCivil,birthChina,obsCivil,obsChina,gender,nowMs) {
            const natal = pillars(birthCivil,birthChina);
            const flow = pillars(obsCivil,obsChina);
            const nextJie = asSolar(obsChina).getLunar().getNextJie().getSolar();
            const period = (gender === 'male' || gender === 'female') ? luckPeriod(birthChina,gender,nowMs) : {value:null,end:null};
            return {natal,flow,luck:period.value, nextTerm:instant(nextJie), nextLuck:period.end};
        }
    };
})();
