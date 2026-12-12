// Work from the four pillars already resolved by Guiguical (local civil day/hour,
// Beijing solar-term year/month). Never recalculate them from a second clock.
(function () {
    const stems = '甲乙丙丁戊己庚辛壬癸';
    const branches = '子丑寅卯辰巳午未申酉戌亥';
    const lu = '寅卯巳午巳午申酉亥子';
    // Tables are branch matches for each of the ten stems, in 甲 through 癸 order.
    // This panel marks individual positions in the chart, never whole-chart judgments.
    // 文昌、国印、天厨 use the common chart tables (the 文昌 variants differ).
    const stemMarks = [
        ['天乙贵人', ['丑未','子申','亥酉','亥酉','丑未','子申','丑未','寅午','卯巳','卯巳']],
        ['太极贵人', ['子午','子午','卯酉','卯酉','辰戌丑未','辰戌丑未','寅亥','寅亥','巳申','巳申']],
        ['文昌贵人', '巳午申酉申酉亥子寅卯'],
        ['国印贵人', '戌亥丑寅丑寅辰巳未申'],
        ['福星贵人', ['寅子','丑卯','寅子','亥','申','未','午','巳','辰','丑卯']]
    ];
    // 《三命通会》卷三〈论金舆〉〈论驿马〉〈论天月德〉〈论德秀〉等。
    // Three-harmony families in branches order share their rules every four positions.
    // key positions below: 申子辰、巳酉丑、寅午戌、亥卯未.
    const branchMarks = [
        ['将星','子酉午卯'], ['华盖','辰丑戌未'], ['驿马','寅亥申巳'],
        ['桃花','酉午卯子'], ['劫煞','巳寅亥申'], ['亡神','亥申巳寅']
    ];
    const monthVirtues = [
        {virtue:'壬癸戊己', talents:['丙辛','甲己']}, {virtue:'庚辛', talents:['乙庚']},
        {virtue:'丙丁', talents:['戊癸']}, {virtue:'甲乙', talents:['丁壬']}
    ];
    // 《五行精纪》八专；《三命通会》孤鸾寡鹄、魁罡、金神。
    const dayMarks = [
        ['八专日', ['甲寅','乙卯','丁未','戊戌','己未','庚申','辛酉','癸丑']],
        ['孤鸾煞', ['乙巳','丁巳','辛亥','戊申','甲寅','丙午','戊午','壬子']],
        ['魁罡', ['庚辰','庚戌','壬辰','戊戌']],
        ['十恶大败', ['甲辰','乙巳','壬申','丙申','丁亥','庚辰','戊戌','癸亥','辛巳','己丑']]
    ];

    function lifeStage(stem, branch) {
        const branchIndex = branches.indexOf(branch);
        const direction = stems.indexOf(stem) % 2 === 0 ? 1 : -1;
        return LunarUtil.CHANG_SHENG[(LunarUtil.CHANG_SHENG_OFFSET[stem] + direction * branchIndex + 12) % 12];
    }

    function spirits(pillars, column) {
        const [year, month, day] = pillars;
        const pillar = pillars[column], stem = pillar[0], branch = pillar[1];
        const found = new Set();
        for (const anchor of new Set([year[0], day[0]])) {
            const index = stems.indexOf(anchor);
            for (const [name, matches] of stemMarks) {
                if (matches[index].includes(branch)) found.add(name);
            }
            if (branch === branches[(branches.indexOf(lu[index]) + 2) % 12]) found.add('金舆');
            // 食神的禄支为天厨。这里只标出支位，不作天厨禄格的判断。
            if (branch === lu[(index + 2) % 10]) found.add('天厨贵人');
        }

        // A year/day branch is compared to the other positions, not to itself.
        for (const anchorIndex of [0, 2]) {
            if (column === anchorIndex) continue;
            const anchor = pillars[anchorIndex], family = branches.indexOf(anchor[1]) % 4;
            for (const [name, table] of branchMarks) {
                if (table[family] === branch) found.add(name);
            }
            if (LunarUtil.getXunKong(anchor).includes(branch)) found.add('空亡');
            if (['辰巳','巳辰','戌亥','亥戌'].includes(anchor[1] + branch)) found.add('天罗地网');
        }

        if (column !== 0) {
            const season = Math.floor(((branches.indexOf(year[1]) + 1) % 12) / 3);
            if (branch === '寅巳申亥'[season]) found.add('孤辰');
            if (branch === '戌丑辰未'[season]) found.add('寡宿');
        }
        const monthIndex = branches.indexOf(month[1]), family = monthIndex % 4;
        const heavenVirtue = '巳庚丁申壬辛亥甲癸寅丙乙'[monthIndex];
        if (stem === heavenVirtue || branch === heavenVirtue) found.add('天德贵人');
        if (stem === '壬庚丙甲'[family]) found.add('月德贵人');

        const rule = monthVirtues[family];
        const knownStems = pillars.filter(Boolean).map(value => value[0]);
        // 德取当旺之干；秀取相合二干，未透齐的合不补造。
        if (rule.virtue.includes(stem) || rule.talents.some(pair =>
            pair.includes(stem) && Array.from(pair).every(value => knownStems.includes(value)))) {
            found.add('德秀贵人');
        }
        if (branch === lu[stems.indexOf(day[0])]) found.add('禄神');
        if (column === 2) {
            for (const [name, dates] of dayMarks) {
                if (dates.includes(day)) found.add(name);
            }
        }
        if (column === 3 && day[0] === '甲' && ['癸酉','己巳','乙丑'].includes(pillar)) {
            found.add('金神');
        }
        return Array.from(found);
    }

    function calculate(natal, gender) {
        const pillars = [natal.year, natal.month, natal.day, natal.hour || null];
        if (pillars.some((pillar, index) => !(index === 3 && pillar === null) && !LunarUtil.JIA_ZI.includes(pillar))) {
            throw Error('四柱干支无效');
        }
        const dayStem = natal.day[0];
        const dayName = gender === 'male' ? '元男' : gender === 'female' ? '元女' : '日主';
        return pillars.map((pillar, index) => {
            if (!pillar) return null;
            const stem = pillar[0], branch = pillar[1];
            return {
                stem, branch, stemElement: LunarUtil.WU_XING_GAN[stem],
                branchElement: LunarUtil.WU_XING_ZHI[branch],
                mainStar: index === 2 ? dayName : LunarUtil.SHI_SHEN[dayStem + stem],
                hiddenStems: LunarUtil.ZHI_HIDE_GAN[branch].map(hidden => ({
                    stem: hidden, element: LunarUtil.WU_XING_GAN[hidden], star: LunarUtil.SHI_SHEN[dayStem + hidden]
                })),
                stage: lifeStage(dayStem, branch), selfStage: lifeStage(stem, branch),
                voidBranches: LunarUtil.getXunKong(pillar), naYin: LunarUtil.NAYIN[pillar],
                spirits: spirits(pillars, index)
            };
        });
    }
    globalThis.GuiguiPillarTable = {calculate};
})();
