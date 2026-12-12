// Run with node --test Tests/birth-overview.cjs from the Xcode project root.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'), vm=require('node:vm'), path=require('node:path');
const api=vm.createContext({});
for(const file of ['lunar-1.7.7','guigui-birth-overview']) {
    const name=path.join(__dirname,'../CalendarResources',file+'.js');
    vm.runInContext(fs.readFileSync(name,'utf8'),api,{filename:name});
}
const today=[2026,12,4,12,0,0];
function calculate(date, china=date, gender='male', known=true, bounds) {
    return api.GuiguiBirthOverview.calculate(date,china,today,gender,known,bounds);
}
test('reference chart, lunar date, two astronomical term instants and auxiliary palaces',()=>{
    const r=calculate([1989,6,11,15,0,0]);
    assert.equal(r.solar,'1989-06-11 15:00:00');
    assert.equal(r.lunar,'1989年五月初八 申时');
    assert.equal(r.zodiac,'蛇');
    assert.equal(r.age,'37周岁');
    assert.equal(r.nominalAge,'虚岁38');
    assert.equal(r.designation,'阴 乾造');
    assert.equal(r.previousTerm.epochMs,Date.parse('1989-06-06T01:05:13+08:00'));
    assert.equal(r.nextTerm.epochMs,Date.parse('1989-07-07T11:19:25+08:00'));
    assert.equal(r.commander,'丙火用事');
    assert.equal(r.constellation,'双子座（Gemini）');
    assert.equal(r.mansion,'星宿 · 南方朱雀');
    assert.equal(r.fetalOrigin,'辛酉（石榴木）');
    assert.equal(r.fetalBreath,'丁亥（屋上土）');
    assert.equal(r.voidBranches,'年 戌亥 · 日 辰巳');
    assert.equal(r.lifePalace,'丁卯（炉中火）');
    assert.equal(r.bodyPalace,r.lifePalace);
    assert.equal(r.lifeGua,'坤卦（西四命）');
});
test('Li Chun instant changes year, duty is continuous up to its day boundary',()=>{
    const before=calculate([2024,2,4,16,27,6]), after=calculate([2024,2,4,16,27,7]);
    assert.equal(before.zodiac,'兔');assert.equal(after.zodiac,'龙');
    assert.notEqual(before.lifeGua,after.lifeGua);
    assert.equal(after.previousTerm.name,'立春');
    assert.equal(calculate([2024,2,9,16,27,6]).commander,'艮土用事');
    assert.equal(calculate([2024,2,9,16,27,7]).commander,'丙火用事');
});
test('unknown time on day of Li Chun and on commander transition never uses noon for a precise field',()=>{
    let r=calculate([2024,2,4,12,0,0],undefined,'male',false);
    assert.equal(r.zodiac,'交节当日，待补时辰');
    assert.match(r.termInterval,/当日交立春/);
    assert.equal(r.solar,'2024-02-04');
    assert.match(r.lunar,/时辰未填/);
    assert.equal(r.lifePalace,'时辰未填');
    r=calculate([2024,2,9,12,0,0],undefined,'male',false);
    assert.match(r.commander,/当日司令交替/);
    assert.doesNotMatch(r.termInterval,/小时/);
    assert.equal(calculate([2024,2,9,12,0,0],undefined,'',true).lifeGua,'性别未填');
});
test('palaces follow the stored civil double-hour and astronomical month independently',()=>{
    const local=[2024,2,4,0,30,0], china=[2024,2,4,16,30,0];
    const localL=api.Solar.fromYmdHms(...local).getLunar(), chinaL=api.Solar.fromYmdHms(...china).getLunar();
    assert.notEqual(localL.getEightChar().getMonth(),chinaL.getEightChar().getMonth());
    const r=calculate(local,china);
    assert.equal(r.zodiac,'龙');
    assert.match(r.lunar,/子时$/);
    assert.equal(r.fetalOrigin,'丁巳（沙中土）');
    const sameMonthAndHour=api.Solar.fromYmdHms(2024,2,5,0,30,0).getLunar().getEightChar();
    assert.equal(r.lifePalace,sameMonthAndHour.getMingGong()+'（'+sameMonthAndHour.getMingGongNaYin()+'）');
    assert.equal(r.bodyPalace,sameMonthAndHour.getShenGong()+'（'+sameMonthAndHour.getShenGongNaYin()+'）');
});
test('traditional month names, leap month, age before birthday and year-end term alias',()=>{
    const r=calculate([2023,3,22,12,0,0]);
    assert.match(r.lunar,/闰二月初一/);
    assert.equal(calculate([2000,12,22,9,36,0]).age,'25周岁');
    assert.equal(calculate([2000,12,22,9,36,0]).nextTerm.name,'小寒');
});
