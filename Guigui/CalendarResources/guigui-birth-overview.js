// Birth-chart details using the same civil day, late-Zi cutoff and instantaneous
// solar-term month as Guiguical. Solar terms from lunar-javascript are UTC+08.
(function () {
    const hourMs = 3600000;
    const dayMs = 24 * hourMs;
    const unknownTime = '时辰未填';
    const termUncertain = '交节当日，待补时辰';
    const signs = {白羊:'Aries', 金牛:'Taurus', 双子:'Gemini', 巨蟹:'Cancer', 狮子:'Leo', 处女:'Virgo',
                   天秤:'Libra', 天蝎:'Scorpio', 射手:'Sagittarius', 摩羯:'Capricorn', 水瓶:'Aquarius', 双鱼:'Pisces'};

    // 《三命通会》卷二〈论人元司事〉第一组分日法。按交节起算的完整日计，
    // 末段持续到下一节；艮土、坤土保留原书所用名称。
    const commandPeriods = {
        寅:[[5,'艮土'],[10,'丙火'],[Infinity,'甲木']], 卯:[[7,'甲木'],[Infinity,'乙木']],
        辰:[[7,'乙木'],[12,'壬水'],[Infinity,'戊土']], 巳:[[7,'戊土'],[12,'庚金'],[Infinity,'丙火']],
        午:[[7,'丙火'],[Infinity,'丁火']], 未:[[7,'丁火'],[12,'甲木'],[Infinity,'己土']],
        申:[[5,'坤土'],[10,'壬水'],[Infinity,'庚金']], 酉:[[7,'庚金'],[Infinity,'辛金']],
        戌:[[7,'辛金'],[12,'丙火'],[Infinity,'戊土']], 亥:[[5,'戊土'],[10,'甲木'],[Infinity,'壬水']],
        子:[[7,'壬水'],[Infinity,'癸水']], 丑:[[7,'癸水'],[12,'庚金'],[Infinity,'己土']]
    };

    function solarOf(parts) { return Solar.fromYmdHms.apply(null, parts); }
    function instant(s) {
        return Date.UTC(s.getYear(), s.getMonth()-1, s.getDay(), s.getHour(), s.getMinute(), s.getSecond()) - 8*hourMs;
    }
    function instantTerm(jie) { return {name:jie.getName(), epochMs:instant(jie.getSolar())}; }
    function duration(ms) {
        const minutes = Math.floor(ms / 60000);
        return Math.floor(minutes/1440) + '天' + Math.floor(minutes%1440/60) + '小时' + (minutes%60) + '分';
    }
    function naYin(gz) { return gz + '（' + LunarUtil.NAYIN[gz] + '）'; }
    function commanderAt(monthBranch, elapsedMs) {
        return commandPeriods[monthBranch].find(segment => elapsedMs < segment[0] * dayMs)[1] + '用事';
    }
    function circle(value, size) { return ((value-1)%size+size)%size+1; }

    // lunar-javascript's MingGong and ShenGong formulas, with the solar-term
    // month/year and birth-local double hour supplied independently for overseas births.
    function palaces(terms, civil) {
        const month = LunarUtil.MONTH_ZHI.indexOf(terms.getMonthZhi());
        const hour = civil.getTimeZhi();
        const sum = month + LunarUtil.MONTH_ZHI.indexOf(hour);
        const life = (sum >= 14 ? 26 : 14) - sum;
        const body = circle(month + LunarUtil.ZHI.indexOf(hour), 12);
        const yearStem = LunarUtil.GAN.indexOf(terms.getYearGan());
        function value(position) {
            return naYin(LunarUtil.GAN[circle(yearStem*2 + position, 10)] + LunarUtil.MONTH_ZHI[position]);
        }
        return {life:value(life), body:value(body)};
    }
    // 《八宅明镜》三元命卦。下元甲子（1984）男七女八，男逆女顺。
    // 以既有四柱的立春年为界；五黄男寄坤二、女寄艮八。
    function lifeGua(year, gender) {
        if (gender !== 'male' && gender !== 'female') return '性别未填';
        const male = gender === 'male';
        let palace = circle(male ? 7-(year-1984) : 8+(year-1984), 9);
        if (palace === 5) palace = male ? 2 : 8;
        return ' 坎坤震巽中乾兑艮离'[palace] + '卦（' + ([1,3,4,9].includes(palace) ? '东四命' : '西四命') + '）';
    }
    function calculate(birthCivil, birthChina, todayCivil, gender, hourKnown, dayBoundsMs) {
        const birth = solarOf(birthCivil), china = solarOf(birthChina);
        const lunar = birth.getLunar(), chinaLunar = china.getLunar();
        const civil = lunar.getEightChar(), terms = chinaLunar.getEightChar();
        civil.setSect(1); terms.setSect(1);
        const birthMs = instant(china), previousTerm = instantTerm(chinaLunar.getPrevJie());
        const nextTerm = instantTerm(chinaLunar.getNextJie());
        // The native caller provides calendar-day boundaries with historical DST applied.
        const bounds = dayBoundsMs || [birthMs - 12*hourMs, birthMs + 12*hourMs];
        const crossing = hourKnown ? null : [previousTerm, nextTerm].find(t => t.epochMs > bounds[0] && t.epochMs < bounds[1]);
        const month = terms.getMonthZhi(), elapsed = birthMs - previousTerm.epochMs;
        let commander = commanderAt(month, elapsed);
        let termInterval = previousTerm.name + '后' + duration(elapsed) + '，' + nextTerm.name + '前' + duration(nextTerm.epochMs-birthMs);
        if (!hourKnown) {
            termInterval = crossing ? '当日交' + crossing.name + '，节前节后待补时辰' : previousTerm.name + '后、' + nextTerm.name + '前，时分未定';
            if (crossing) commander = termUncertain;
            else if (commanderAt(month, bounds[0]-previousTerm.epochMs) !== commanderAt(month, bounds[1]-1-previousTerm.epochMs)) {
                commander = '当日司令交替，待补时辰';
            }
        }
        const age = todayCivil[0] - birth.getYear() -
            (todayCivil[1]*100 + todayCivil[2] < birth.getMonth()*100 + birth.getDay() ? 1 : 0);
        const todayLunarYear = Solar.fromYmd(todayCivil[0],todayCivil[1],todayCivil[2]).getLunar().getYear();
        const sex = gender === 'male' ? '乾造' : gender === 'female' ? '坤造' : '';
        const uncertainYear = crossing && crossing.name === '立春';
        const yearPolarity = LunarUtil.GAN.indexOf(terms.getYearGan())%2 === 1 ? '阳' : '阴';
        let pillarYear = china.getYear();
        if (LunarUtil.JIA_ZI[(pillarYear-4)%60] !== terms.getYear()) pillarYear--;
        const palace = hourKnown ? palaces(terms,civil) : null;
        const sign = birth.getXingZuo(), dayStem = civil.getDayGan();
        return {
            solar:hourKnown ? birth.toYmdHms() : birth.toYmd(),
            lunar:lunar.getYear() + '年' + lunar.getMonthInChinese() + '月' + lunar.getDayInChinese() +
                (hourKnown ? ' ' + civil.getTimeZhi() + '时' : '（时辰未填）'),
            zodiac:uncertainYear ? termUncertain : chinaLunar.getYearShengXiaoExact(),
            age:age + '周岁', nominalAge:'虚岁' + (todayLunarYear-lunar.getYear()+1),
            designation:sex ? (uncertainYear ? sex + ' · 年阴阳待定' : yearPolarity + ' ' + sex) : '性别未填',
            previousTerm, nextTerm, termInterval, commander,
            constellation:sign + '座（' + signs[sign] + '）', mansion:lunar.getXiu() + '宿 · ' + lunar.getGong() + '方' + lunar.getShou(),
            fetalOrigin:crossing ? termUncertain : naYin(terms.getTaiYuan()), fetalBreath:naYin(civil.getTaiXi()),
            voidBranches:'年 ' + (uncertainYear ? '待定' : terms.getYearXunKong()) + ' · 日 ' + civil.getDayXunKong(),
            lifePalace:palace ? palace.life : unknownTime, bodyPalace:palace ? palace.body : unknownTime,
            lifeGua:uncertainYear ? termUncertain : lifeGua(pillarYear,gender), dayMaster:dayStem + LunarUtil.WU_XING_GAN[dayStem]
        };
    }
    globalThis.GuiguiBirthOverview = {calculate};
})();
