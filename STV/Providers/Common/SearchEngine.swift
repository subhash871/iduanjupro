import Combine
import Foundation

enum SearchSortMode: String, CaseIterable, Identifiable, Sendable {
    case relevance, sources, episodes, newest

    var id: String { rawValue }
    var title: String {
        switch self {
        case .relevance: return "综合精排"
        case .sources: return "多源优先"
        case .episodes: return "集数最多"
        case .newest: return "最新更新"
        }
    }
}

enum SearchTypeFilter: String, CaseIterable, Identifiable, Sendable {
    case all, shortDrama, longVideo, cms

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .shortDrama: return "短剧"
        case .longVideo: return "长视频"
        case .cms: return "采集站"
        }
    }

    func matches(_ item: HGSeries) -> Bool {
        switch self {
        case .all: return true
        case .shortDrama: return !item.source.isLongVideo
        case .longVideo: return item.source.isLongVideo
        case .cms: return item.source.cmsKey != nil
        }
    }
}

struct SourceSearchStatus: Identifiable, Hashable, Sendable {
    enum State: Hashable, Sendable {
        case pending
        case success(count: Int, latencyMs: Int)
        case timeout
        case failed(String)
        case circuitOpen
    }

    let source: DramaSource
    var state: State
    var id: String { source.rawValue }
}

struct RankedSearchGroup: Identifiable, Hashable {
    let key: String
    let canonicalTitle: String
    let items: [HGSeries]
    let relevanceScore: Double
    let matchHighlights: [String]

    var id: String { key }
    var primary: HGSeries { items[0] }
    var sourceCount: Int { Set(items.map(\.source)).count }
    var asLegacyGroup: SearchResultGroup { SearchResultGroup(key: key, items: items) }
}

enum TraditionalChineseNormalizer {
    // Adjacent traditional/simplified scalar pairs, generated once from ICU's
    // Traditional-Simplified transform. No transliterator on the search hot path.
    private static let mapping: [Unicode.Scalar: Unicode.Scalar] = {
        let pairs = """
        丟丢並并乾干亂乱亙亘亞亚佇伫佈布佔占併并來来侖仑侶侣侷局俁俣係系俔伣俠侠俬私俱具倀伥倆俩倈俫倉仓個个們们倖幸倣仿倫伦偉伟側侧偵侦
        偽伪傑杰傖伧傘伞備备傢家傭佣傯偬傳传傴伛債债傷伤傾倾僂偻僅仅僇戮僉佥僑侨僕仆僞伪僥侥僨偾僱雇價价儀仪儂侬億亿儈侩儉俭儐傧儔俦儕侪
        儘尽償偿優优儲储儷俪儸㑩儺傩儻傥儼俨兇凶兌兑兒儿兗兖內内兩两冊册冪幂凈净凍冻凜凛凱凯別别刪删剄刭則则剋克剎刹剗刬剛刚剝剥剮剐剴剀
        創创剷铲劃划劇剧劉刘劊刽劌刿劍剑劏㓥劑剂劚㔉勁劲動动勗勖務务勛勋勝胜勞劳勢势勩勚勱劢勳勋勵励勸劝勻匀匭匦匯汇匱匮區区協协卹恤卻却
        厙厍厠厕厭厌厲厉厴厣參参叄叁叢丛吒咤吢吣吳吴吶呐呂吕咷啕咼呙員员唄呗唚吣唸念問问啓启啞哑啟启啢唡喎㖞喚唤喨亮喪丧喫吃喬乔單单喲哟
        嗆呛嗇啬嗊唝嗎吗嗚呜嗩唢嗶哔嘆叹嘍喽嘔呕嘖啧嘗尝嘜唛嘩哗嘮唠嘯啸嘰叽嘵哓嘸呒嘽啴噓嘘噚㖊噝咝噠哒噥哝噦哕噯嗳噲哙噴喷噸吨噹当嚀咛
        嚇吓嚌哜嚐尝嚕噜嚙啮嚥咽嚦呖嚨咙嚮向嚲亸嚳喾嚴严嚶嘤囀啭囁嗫囂嚣囅冁囈呓囉啰囍禧囑嘱囓啮囪囱圇囵國国圍围園园圓圆圖图團团垵埯埡垭
        埰采執执堅坚堊垩堖垴堝埚堯尧報报場场塊块塋茔塏垲塒埘塗涂塚冢塢坞塤埙塵尘塹堑墊垫墜坠墮堕墳坟墻墙墾垦壇坛壋垱壎埙壓压壘垒壙圹壚垆
        壜坛壞坏壟垄壠垅壢坜壩坝壯壮壺壶壼壸壽寿夠够夢梦夥伙夾夹奐奂奧奥奩奁奪夺奬奖奮奋奼姹妝妆姊姐姍姗姦奸姪侄娛娱婁娄婦妇婭娅媧娲媯妫
        媼媪媽妈嫋袅嫗妪嫵妩嫻娴嫿婳嬀妫嬈娆嬋婵嬌娇嬙嫱嬝袅嬡嫒嬤嬷嬪嫔嬰婴嬸婶孃娘孌娈孫孙學学孿孪宮宫寢寝實实寧宁審审寫写寬宽寵宠寶宝
        尅克將将專专尋寻對对導导尷尴屆届屍尸屓屃屜屉屢屡層层屨屦屬属岡冈峴岘島岛峽峡崍崃崑昆崗岗崙仑崢峥崬岽嵐岚嶁嵝嶄崭嶇岖嶔嵚嶗崂嶠峤
        嶢峣嶧峄嶮崄嶴岙嶸嵘嶺岭嶼屿巋岿巒峦巔巅巖岩巰巯帥帅師师帳帐帶带幀帧幃帏幗帼幘帻幟帜幣币幫帮幬帱幹干幾几庫库廁厕廂厢廄厩廈厦廚厨
        廝厮廟庙廠厂廡庑廢废廣广廩廪廬庐廳厅廻回弒弑弔吊弳弪張张強强彆别彈弹彌弥彎弯彙汇彞彝彥彦彿佛後后徑径從从徠徕復复徬彷徵征徹彻恆恒
        恥耻悅悦悞悮悳德悵怅悶闷悽凄惡恶惱恼惲恽惻恻愛爱愜惬愨悫愴怆愷恺愾忾慄栗慇殷態态慍愠慘惨慚惭慟恸慣惯慤悫慪怄慫怂慮虑慳悭慶庆慼戚
        慾欲憂忧憊惫憐怜憑凭憒愦憚惮憤愤憫悯憮怃憲宪憶忆懃勤懇恳應应懌怿懍懔懞蒙懟怼懣懑懨恹懮忧懲惩懶懒懷怀懸悬懺忏懼惧懾慑戀恋戇戆戔戋
        戧戗戩戬戰战戱戯戲戏戶户拋抛挩捝挾挟捨舍捫扪捲卷掃扫掄抡掗挜掙挣掛挂採采揀拣揚扬換换揮挥搆构損损搖摇搗捣搥捶搧扇搨拓搵揾搶抢搾榨
        摀捂摑掴摜掼摟搂摯挚摳抠摶抟摺折摻掺撈捞撏挦撐撑撓挠撚捻撝㧑撟挢撢掸撣掸撥拨撫抚撲扑撳揿撻挞撾挝撿捡擁拥擄掳擇择擊击擋挡擓㧟擔担
        據据擠挤擣捣擬拟擯摈擰拧擱搁擲掷擴扩擷撷擺摆擻擞擼撸擾扰攄摅攆撵攏拢攔拦攖撄攙搀攛撺攜携攝摄攢攒攣挛攤摊攪搅攬揽敗败敘叙敵敌數数
        斂敛斃毙斕斓斬斩斷断於于昇升時时晉晋晝昼暈晕暉晖暘旸暢畅暫暂暱昵曄晔曆历曇昙曉晓曏向曖暧曠旷曨昽曬晒書书會会朧胧東东枒丫柵栅桿杆
        梔栀梘枧條条梟枭梲棁棄弃棖枨棗枣棟栋棧栈棲栖棶梾椏桠楊杨楓枫楨桢業业極极榖谷榪杩榮荣榲榅榿桤構构槍枪槓杠槖橐槤梿槧椠槨椁槳桨樁桩
        樂乐樅枞樑梁樓楼標标樞枢樣样樸朴樹树樺桦橈桡橋桥機机橢椭橫横檁檩檉柽檔档檜桧檝楫檟槚檢检檣樯檮梼檯台檳槟檸柠檻槛櫃柜櫓橹櫚榈櫛栉
        櫝椟櫞橼櫟栎櫥橱櫧槠櫨栌櫪枥櫫橥櫬榇櫱蘖櫳栊櫸榉櫺棂櫻樱欄栏權权欏椤欒栾欖榄欞棂欵款欽钦歎叹歐欧歛敛歟欤歡欢歲岁歷历歸归歿殁殘残
        殞殒殤殇殨㱮殫殚殮殓殯殡殰㱩殲歼殺杀殼壳毀毁毆殴毬球毿毵氂牦氈毡氌氇氣气氫氢氬氩氳氲氹凼氾泛汎泛汙污決决沍冱沒没沖冲況况洩泄洶汹
        浹浃涇泾涼凉淒凄淚泪淥渌淨净淪沦淵渊淶涞淺浅渙涣減减渦涡測测渾浑湊凑湞浈湧涌湯汤溈沩準准溝沟溫温溼湿滄沧滅灭滌涤滎荥滬沪滯滞滲渗
        滷卤滸浒滻浐滾滚滿满漁渔漚沤漢汉漣涟漬渍漲涨漵溆漸渐漿浆潁颍潑泼潔洁潙沩潛潜潤润潯浔潰溃潷滗潿涠澀涩澆浇澇涝澗涧澠渑澤泽澦滪澩泶
        澮浍澱淀濁浊濃浓濕湿濘泞濟济濤涛濫滥濬浚濰潍濱滨濺溅濼泺濾滤瀅滢瀆渎瀇㲿瀉泻瀋沈瀏浏瀕濒瀘泸瀝沥瀟潇瀠潆瀦潴瀧泷瀨濑瀰弥瀲潋瀾澜
        灃沣灄滠灑洒灕漓灘滩灝灏灠漤灣湾灤滦灧滟災灾為为烏乌烴烃無无煉炼煒炜煙烟煢茕煥焕煩烦煬炀煱㶽熅煴熒荧熗炝熱热熲颎熾炽燁烨燄焰燈灯
        燉炖燐磷燒烧燙烫燜焖營营燦灿燬毁燭烛燴烩燶㶶燻熏燼烬燾焘燿耀爍烁爐炉爛烂爭争爲为爺爷爾尔牀床牆墙牋笺牘牍牽牵犖荦犢犊犧牺狀状狹狭
        狽狈猙狰猶犹猻狲獁犸獃呆獄狱獅狮獎奖獨独獪狯獫猃獮狝獰狞獱㺍獲获獵猎獷犷獸兽獺獭獻献獼猕玀猡現现琺珐琿珲瑋玮瑒玚瑣琐瑤瑶瑩莹瑪玛
        瑯琅瑲玱璉琏璣玑璦瑷璫珰環环璽玺瓊琼瓏珑瓔璎瓚瓒甌瓯甕瓮產产産产畝亩畢毕畫画異异當当疇畴疊叠痀佝痙痉痠酸痾疴瘂痖瘋疯瘍疡瘓痪瘞瘗
        瘡疮瘧疟瘮瘆瘲疭瘺瘘瘻瘘療疗癆痨癇痫癉瘅癒愈癘疠癟瘪癡痴癢痒癤疖癥症癧疬癩癞癬癣癭瘿癮瘾癰痈癱瘫癲癫發发皁皂皚皑皰疱皸皲皺皱盃杯
        盜盗盞盏盡尽監监盤盘盧卢盪荡眞真眥眦眾众睏困睜睁睞睐睪睾瞇眯瞘眍瞜䁖瞞瞒瞭了瞶瞆瞼睑矓眬矚瞩矯矫砲炮硏研硜硁硤硖硨砗硯砚碩硕碭砀
        碸砜確确碼码磑硙磚砖磣碜磧碛磯矶磽硗礆硷礎础礙碍礡礴礦矿礪砺礫砾礬矾礮炮礱砻祕秘祿禄禍祸禎祯禕祎禡祃禦御禪禅禮礼禰祢禱祷禿秃秈籼
        稅税稈秆稏䅉稜棱稟禀種种稱称穀谷穌稣積积穎颖穠秾穡穑穢秽穩稳穫获穭稆窩窝窪洼窮穷窯窑窵窎窶窭窺窥竄窜竅窍竇窦竈灶竊窃竪竖競竞筆笔
        筍笋筧笕筴䇲箇个箋笺箎篪箏筝箝钳節节範范築筑篋箧篔筼篤笃篩筛篳筚簀箦簆筘簍篓簞箪簡简簣篑簫箫簷檐簹筜簽签簾帘籃篮籌筹籐藤籙箓籜箨
        籟籁籠笼籤签籩笾籪簖籬篱籮箩籲吁粧妆粵粤糝糁糞粪糧粮糰团糲粝糴籴糶粜糹纟糾纠紀纪紂纣約约紅红紆纡紇纥紈纨紉纫紋纹納纳紐纽紓纾純纯
        紕纰紖纼紗纱紘纮紙纸級级紛纷紜纭紝纴紡纺紬䌷紮扎細细紱绂紲绁紳绅紵纻紹绍紺绀紼绋紿绐絀绌終终絃弦組组絅䌹絆绊絎绗結结絕绝絛绦絝绔
        絞绞絡络絢绚給给絨绒絰绖統统絲丝絳绛絶绝絹绢綁绑綃绡綆绠綈绨綉绣綌绤綏绥綐䌼綑捆經经綜综綞缍綠绿綢绸綣绻綫线綬绶維维綯绹綰绾綱纲
        網网綳绷綴缀綵彩綸纶綹绺綺绮綻绽綽绰綾绫綿绵緄绲緇缁緊紧緋绯緑绿緒绪緓绬緔绱緗缃緘缄緙缂線线緝缉緞缎締缔緡缗緣缘緦缌編编緩缓緬缅
        緯纬緱缑緲缈練练緶缏緹缇緻致縈萦縉缙縊缢縋缒縐绉縑缣縕缊縗缞縛缚縝缜縞缟縟缛縣县縧绦縫缝縭缡縮缩縱纵縲缧縳䌸縴纤縵缦縶絷縷缕縹缥
        總总績绩繃绷繅缫繆缪繒缯織织繕缮繚缭繞绕繡绣繢缋繩绳繪绘繫系繭茧繮缰繯缳繰缲繳缴繸䍁繹绎繼继繽缤繾缱繿䍀纈缬纊纩續续纍累纏缠纓缨
        纔才纖纤纘缵纜缆缽钵罈坛罌罂罎坛罣挂罰罚罵骂罷罢羅罗羆罴羈羁羋芈羣群羥羟羨羡義义羶膻習习翫玩翹翘翺翱耬耧耮耢聖圣聞闻聯联聰聪聲声
        聳耸聵聩聶聂職职聹聍聽听聾聋肅肃脅胁脈脉脛胫脣唇脫脱脹胀腎肾腖胨腡脶腦脑腫肿腳脚腸肠膃腽膚肤膠胶膩腻膽胆膾脍膿脓臉脸臍脐臏膑臘腊
        臚胪臟脏臠脔臢臜臥卧臨临臺台與与興兴舉举舊旧舖铺艙舱艤舣艦舰艫舻艱艰艷艳芻刍苧苎茲兹荊荆荳豆莊庄莖茎莢荚莧苋菓果華华菸烟萇苌萊莱
        萬万萵莴葉叶葒荭著着葤荮葦苇葯药葷荤蒐搜蒓莼蒔莳蒞莅蒼苍蓀荪蓆席蓋盖蓮莲蓯苁蓽荜蔔卜蔞蒌蔣蒋蔥葱蔦茑蔭荫蔴麻蕁荨蕆蒇蕎荞蕒荬蕓芸
        蕕莸蕘荛蕢蒉蕩荡蕪芜蕭萧蕷蓣薀蕰薈荟薊蓟薌芗薑姜薔蔷薘荙薟莶薦荐薩萨薳䓕薴苎薺荠藉借藍蓝藎荩藝艺藥药藪薮藴蕴藶苈藷薯藹蔼藺蔺蘄蕲
        蘆芦蘇苏蘊蕴蘋苹蘚藓蘞蔹蘢茏蘭兰蘺蓠蘿萝虆蔂處处虛虚虜虏號号虧亏虯虬蛺蛱蛻蜕蜆蚬蝕蚀蝟猬蝦虾蝨虱蝸蜗螄蛳螞蚂螢萤螮䗖螻蝼螿螀蟄蛰
        蟈蝈蟎螨蟣虮蟬蝉蟯蛲蟲虫蟶蛏蟻蚁蠅蝇蠆虿蠍蝎蠐蛴蠑蝾蠔蚝蠟蜡蠣蛎蠧蠹蠨蟏蠱蛊蠶蚕蠻蛮衆众衊蔑術术衚胡衛卫衝冲袞衮袴绔裊袅裏里補补
        裝装裡里製制複复褌裈褘袆褲裤褳裢褸褛褻亵襇裥襏袯襖袄襝裣襠裆襤褴襪袜襬䙓襯衬襲袭覈核見见覎觃規规覓觅視视覘觇覡觋覥觍覦觎親亲覬觊
        覯觏覲觐覷觑覺觉覽览覿觌觀观觴觞觶觯觸触訁讠訂订訃讣計计訊讯訌讧討讨訐讦訒讱訓训訕讪訖讫託托記记訛讹訝讶訟讼訢䜣訣诀訥讷訩讻訪访
        設设許许訴诉訶诃診诊註注証证詁诂詆诋詎讵詐诈詒诒詔诏評评詖诐詗诇詘诎詛诅詞词詠咏詡诩詢询詣诣試试詩诗詫诧詬诟詭诡詮诠詰诘話话該该
        詳详詵诜詼诙詿诖誄诔誅诛誆诓誇夸誌志認认誑诳誒诶誕诞誘诱誚诮語语誠诚誡诫誣诬誤误誥诰誦诵誨诲說说説说誰谁課课誶谇誹诽誼谊誾訚調调
        諂谄諄谆談谈諉诿請请諍诤諏诹諑诼諒谅論论諗谂諛谀諜谍諝谞諞谝諡谥諢诨諤谔諦谛諧谐諫谏諭谕諮谘諱讳諳谙諶谌諷讽諸诸諺谚諼谖諾诺謀谋
        謁谒謂谓謄誊謅诌謊谎謎谜謐谧謔谑謖谡謗谤謙谦謚谥講讲謝谢謠谣謡谣謨谟謫谪謬谬謭谫謳讴謹谨謾谩譁哗譅䜧證证譎谲譏讥譖谮識识譙谯譚谭
        譜谱譟噪譫谵譯译議议譴谴護护譸诪譽誉譾谫讀读變变讌䜩讎雠讒谗讓让讕谰讖谶讚赞讜谠讞谳豈岂豎竖豐丰豔艳豬猪豶豮貍狸貓猫貙䝙貝贝貞贞
        貟贠負负財财貢贡貧贫貨货販贩貪贪貫贯責责貯贮貰贳貲赀貳贰貴贵貶贬買买貸贷貺贶費费貼贴貽贻貿贸賀贺賁贲賂赂賃赁賄贿賅赅資资賈贾賊贼
        賑赈賒赊賓宾賕赇賙赒賚赉賜赐賞赏賠赔賡赓賢贤賣卖賤贱賦赋賧赕質质賫赍賬账賭赌賰䞐賴赖賵赗賸剩賺赚賻赙購购賽赛賾赜贄贽贅赘贇赟贈赠
        贊赞贋赝贍赡贏赢贐赆贓赃贔赑贖赎贗赝贛赣贜赃赬赪趕赶趙赵趨趋趲趱跡迹跤交跼局踐践踡蜷踰逾踴踊蹌跄蹕跸蹟迹蹣蹒蹤踪蹧糟蹺跷躂跶躉趸
        躊踌躋跻躍跃躑踯躒跞躓踬躕蹰躚跹躡蹑躥蹿躦躜躪躏軀躯車车軋轧軌轨軍军軑轪軒轩軔轫軛轭軟软軤轷軫轸軲轱軸轴軹轵軺轺軻轲軼轶軾轼較较
        輅辂輇辁輈辀載载輊轾輒辄輓挽輔辅輕轻輛辆輜辎輝辉輞辋輟辍輥辊輦辇輩辈輪轮輬辌輯辑輳辏輸输輻辐輾辗輿舆轀辒轂毂轄辖轅辕轆辘轉转轍辙
        轎轿轔辚轝舆轟轰轡辔轢轹轤轳辦办辭辞辮辫辯辩農农迴回逕迳這这連连週周進进遊游運运過过達达違违遙遥遜逊遞递遠远適适遯遁遲迟遷迁選选
        遺遗遼辽邁迈還还邇迩邊边邏逻邐逦郟郏郵邮鄆郓鄉乡鄒邹鄔邬鄖郧鄧邓鄭郑鄰邻鄲郸鄴邺鄶郐鄺邝酇酂酈郦醃腌醖酝醜丑醞酝醫医醬酱醱酦醼宴
        釀酿釁衅釃酾釅酽釋释釐厘釒钅釓钆釔钇釕钌釗钊釘钉釙钋針针釣钓釤钐釦扣釧钏釩钒釵钗釷钍釹钕釺钎鈀钯鈁钫鈃钘鈄钭鈈钚鈉钠鈍钝鈎钩鈐钤
        鈑钣鈒钑鈔钞鈕钮鈞钧鈣钙鈥钬鈦钛鈧钪鈮铌鈰铈鈳钶鈴铃鈷钴鈸钹鈹铍鈺钰鈽钸鈾铀鈿钿鉀钾鉅钜鉈铊鉉铉鉋铇鉍铋鉑铂鉕钷鉗钳鉚铆鉛铅鉞钺
        鉢钵鉤钩鉦钲鉬钼鉭钽鉶铏鉸铰鉺铒鉻铬鉿铪銀银銃铳銅铜銍铚銑铣銓铨銖铢銘铭銚铫銛铦銜衔銠铑銣铷銥铱銦铟銨铵銩铥銪铕銫铯銬铐銱铞銲焊
        銳锐銷销銹锈銻锑銼锉鋁铝鋃锒鋅锌鋇钡鋌铤鋏铗鋒锋鋙铻鋝锊鋟锓鋣铘鋤锄鋥锃鋦锔鋨锇鋩铓鋪铺鋭锐鋮铖鋯锆鋰锂鋱铽鋶锍鋸锯鋼钢錁锞錄录
        錆锖錇锫錈锩錏铔錐锥錒锕錕锟錘锤錙锱錚铮錛锛錟锬錠锭錡锜錢钱錦锦錨锚錩锠錫锡錮锢錯错録录錳锰錶表錸铼鍀锝鍁锨鍃锪鍆钔鍇锴鍈锳鍊炼
        鍋锅鍍镀鍔锷鍘铡鍚钖鍛锻鍠锽鍤锸鍥锲鍩锘鍬锹鍰锾鍵键鍶锶鍺锗鍾钟鎂镁鎄锿鎇镅鎊镑鎔镕鎖锁鎗枪鎘镉鎚锤鎛镈鎡镃鎢钨鎣蓥鎦镏鎧铠鎩铩
        鎪锼鎬镐鎮镇鎰镒鎲镋鎳镍鎵镓鎸镌鎿镎鏃镞鏇镟鏈链鏌镆鏍镙鏐镠鏑镝鏗铿鏘锵鏜镗鏝镘鏞镛鏟铲鏡镜鏢镖鏤镂鏨錾鏰镚鏵铧鏷镤鏹镪鏽锈鐃铙
        鐋铴鐐镣鐒铹鐓镦鐔镡鐘钟鐙镫鐝镢鐠镨鐦锎鐧锏鐨镄鐫镌鐮镰鐲镯鐳镭鐵铁鐶镮鐸铎鐺铛鐿镱鑄铸鑊镬鑌镔鑑鉴鑒鉴鑔镲鑕锧鑞镴鑠铄鑣镳鑥镥
        鑭镧鑰钥鑱镵鑲镶鑷镊鑹镩鑼锣鑽钻鑾銮鑿凿钁䦆長长門门閂闩閃闪閆闫閈闬閉闭開开閌闶閎闳閏闰閑闲閒闲間间閔闵閘闸閡阂関关閣阁閥阀閧哄
        閨闺閩闽閫阃閬阆閭闾閱阅閲阅閶阊閹阉閻阎閼阏閽阍閾阈閿阌闃阒闆板闇暗闈闱闊阔闋阕闌阑闍阇闐阗闒阘闓闿闔阖闕阙闖闯闘斗關关闞阚闠阓
        闡阐闢辟闤阛闥闼阨厄阪坂陘陉陝陕陞升陣阵陰阴陳陈陸陆陽阳隄堤隉陧隊队階阶隕陨際际隨随險险隱隐隴陇隸隶隻只雋隽雖虽雙双雛雏雜杂雞鸡
        離离難难雲云電电霑沾霢霡霧雾霽霁靂雳靄霭靈灵靚靓靜静靦腼靨靥靷纼鞀鼗鞏巩鞝绱鞽鞒韁缰韃鞑韉鞯韋韦韌韧韍韨韓韩韙韪韜韬韞韫韮韭韻韵
        響响頁页頂顶頃顷項项順顺頇顸須须頊顼頌颂頎颀頏颃預预頑顽頒颁頓顿頗颇領领頜颌頡颉頤颐頦颏頭头頮颒頰颊頲颋頴颕頷颔頸颈頹颓頻频頽颓
        顆颗題题額额顎颚顏颜顒颙顓颛顔颜願愿顙颡顛颠類类顢颟顥颢顧顾顫颤顬颥顯显顰颦顱颅顳颞顴颧風风颭飐颮飑颯飒颱台颳刮颶飓颸飔颺飏颻飖
        颼飕飀飗飄飘飆飙飈飚飛飞飠饣飢饥飣饤飥饦飩饨飪饪飫饫飭饬飯饭飲饮飴饴飼饲飽饱飾饰飿饳餃饺餄饸餅饼餉饷養养餌饵餎饹餏饻餑饽餒馁餓饿
        餕馂餖饾餘余餚肴餛馄餜馃餞饯餡馅館馆餬糊餱糇餳饧餵喂餶馉餷馇餺馎餼饩餽馈餾馏餿馊饁馌饃馍饅馒饈馐饉馑饊馓饋馈饌馔饑饥饒饶饗飨饜餍
        饞馋饢馕馬马馭驭馮冯馱驮馳驰馴驯馹驲駁驳駐驻駑驽駒驹駔驵駕驾駘骀駙驸駛驶駝驼駟驷駡骂駢骈駭骇駰骃駱骆駸骎駿骏騁骋騂骍騅骓騌骔騍骒
        騎骑騏骐騖骛騙骗騤骙騧䯄騫骞騭骘騮骝騰腾騶驺騷骚騸骟騾骡驀蓦驁骜驂骖驃骠驄骢驅驱驊骅驌骕驍骁驏骣驕骄驗验驚惊驛驿驟骤驢驴驤骧驥骥
        驦骦驪骊驫骉骯肮髏髅髒脏體体髕髌髖髋髮发鬀剃鬆松鬍胡鬚须鬢鬓鬥斗鬧闹鬨哄鬩阋鬭斗鬮阄鬱郁魎魉魘魇魚鱼魛鱽魢鱾魨鲀魯鲁魴鲂魷鱿魺鲄
        鮁鲅鮃鲆鮊鲌鮋鲉鮍鲏鮎鲇鮐鲐鮑鲍鮒鲋鮓鲊鮚鲒鮜鲘鮝鲞鮞鲕鮦鲖鮪鲔鮫鲛鮭鲑鮮鲜鮳鲓鮶鲪鮺鲝鯀鲧鯁鲠鯇鲩鯉鲤鯊鲨鯒鲬鯔鲻鯕鲯鯖鲭鯛鲷
        鯝鲴鯡鲱鯢鲵鯤鲲鯧鲳鯨鲸鯪鲮鯫鲰鯰鲶鯴鲺鯷鳀鯽鲫鯿鳊鰁鳈鰂鲗鰃鳂鰈鲽鰉鳇鰍鳅鰏鲾鰐鳄鰒鳆鰓鳃鰜鳒鰟鳑鰠鳋鰣鲥鰥鳏鰨鳎鰩鳐鰭鳍鰮鳁
        鰱鲢鰲鳌鰳鳓鰵鳘鰷鲦鰹鲣鰺鲹鰻鳗鰼鳛鰾鳔鱂鳉鱅鳙鱈鳕鱉鳖鱒鳟鱔鳝鱖鳜鱗鳞鱘鲟鱝鲼鱟鲎鱠鲙鱣鳣鱤鳡鱧鳢鱨鲿鱭鲚鱯鳠鱷鳄鱸鲈鱺鲡鳥鸟
        鳧凫鳩鸠鳬凫鳲鸤鳳凤鳴鸣鳶鸢鳾䴓鴆鸩鴇鸨鴉鸦鴒鸰鴕鸵鴛鸳鴝鸲鴞鸮鴟鸱鴣鸪鴦鸯鴨鸭鴯鸸鴰鸹鴴鸻鴷䴕鴻鸿鴿鸽鵁䴔鵂鸺鵃鸼鵐鹀鵑鹃鵒鹆
        鵓鹁鵜鹈鵝鹅鵠鹄鵡鹉鵪鹌鵬鹏鵮鹐鵯鹎鵲鹊鵷鹓鵾鹍鶄䴖鶇鸫鶉鹑鶊鹒鶓鹋鶖鹙鶘鹕鶚鹗鶡鹖鶥鹛鶩鹜鶪䴗鶬鸧鶯莺鶲鹟鶴鹤鶹鹠鶺鹡鶻鹘鶼鹣
        鷀鹚鷁鹢鷂鹞鷄鸡鷈䴘鷊鹝鷓鹧鷖鹥鷗鸥鷙鸷鷚鹨鷥鸶鷦鹪鷫鹔鷯鹩鷲鹫鷳鹇鷸鹬鷹鹰鷺鹭鷽鸴鷿䴙鸂㶉鸇鹯鸌鹱鸏鹲鸕鸬鸘鹴鸚鹦鸛鹳鸝鹂鸞鸾
        鹵卤鹹咸鹺鹾鹼碱鹽盐麗丽麤粗麥麦麩麸麯曲麵面麼么麽么黃黄黌黉點点黨党黲黪黴霉黶黡黷黩黽黾黿鼋鼇鳌鼈鳖鼉鼍鼕冬鼴鼹齊齐齋斋齎赍齏齑
        齒齿齔龀齕龁齗龂齙龅齜龇齟龃齠龆齡龄齣出齦龈齧啮齩咬齪龊齬龉齲龋齶腭齷龌龍龙龎厐龐庞龔龚龕龛龜龟
        """
        var table: [Unicode.Scalar: Unicode.Scalar] = [:]
        table.reserveCapacity(2840)
        var scalars = pairs.unicodeScalars.makeIterator()
        while let original = scalars.next() {
            if original == "\n" { continue }
            if let simplified = scalars.next() { table[original] = simplified }
        }
        return table
    }()

    static func toSimplified(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 >= 0x80 }) else { return text }
        var output = ""
        output.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            output.unicodeScalars.append(mapping[scalar] ?? scalar)
        }
        return output
    }
}

enum SmartSearchRanker {
    static func canonicalKey(_ raw: String) -> String {
        SearchResultGrouper.normalizeTitle(TraditionalChineseNormalizer.toSimplified(raw))
    }

    // Bigrams retain signal in short Chinese titles. Trigrams disambiguate
    // longer titles that happen to share several very common character pairs.
    private static func grams(_ text: String) -> Set<Substring> {
        var result = Set<Substring>()
        var start = text.startIndex
        while start < text.endIndex {
            let second = text.index(after: start)
            guard second < text.endIndex else { break }
            let end = text.index(after: second)
            result.insert(text[start..<end])
            if end < text.endIndex { result.insert(text[start...end]) }
            start = second
        }
        return result
    }

    private static func dice(_ a: Set<Substring>, _ b: Set<Substring>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let (small, large) = a.count < b.count ? (a, b) : (b, a)
        let common = small.reduce(0) { $0 + (large.contains($1) ? 1 : 0) }
        return 2 * Double(common) / Double(a.count + b.count)
    }

    static func trigramSimilarity(_ a: String, _ b: String) -> Double {
        a == b ? 1 : dice(grams(a), grams(b))
    }

    /// Banded Levenshtein. A result of 9 represents any distance over 8.
    static func editDistance(_ a: String, _ b: String) -> Int {
        distance(a, b, limit: 8)
    }

    private static func distance(_ a: String, _ b: String, limit: Int) -> Int {
        if a == b { return 0 }
        let n = a.count, m = b.count
        let overflow = limit + 1
        guard abs(n - m) <= limit else { return overflow }
        if n == 0 || m == 0 { return max(n, m) }
        let x = Array(a), y = Array(b)
        var previous = Array(0...m)
        var current = Array(repeating: overflow, count: m + 1)
        for i in 1...n {
            let low = max(1, i - limit), high = min(m, i + limit)
            current[low - 1] = low == 1 ? i : overflow
            var best = overflow
            for j in low...high {
                let substitution = previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)
                current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
                best = min(best, current[j])
            }
            guard best <= limit else { return overflow }
            if high < m { current[high + 1] = overflow }
            swap(&previous, &current)
        }
        return min(previous[m], overflow)
    }

    fileprivate struct Query {
        let key: String
        let tokens: Set<Substring>
        let isLatin: Bool

        init(_ raw: String) {
            let normalized = canonicalKey(raw)
            key = normalized
            tokens = grams(normalized)
            isLatin = normalized.utf8.allSatisfy { $0 < 128 } && normalized.contains(where: \.isLetter)
        }
    }

    fileprivate struct Candidate: Sendable {
        let item: HGSeries
        let key: String
        let match: Double
        let highlights: [String]

        init(_ item: HGSeries, query: Query) {
            self.item = item
            let title = canonicalKey(item.title)
            key = title
            let q = query.key
            var points = 0.0
            var reasons: [String] = []
            if !q.isEmpty {
                if title == q {
                    points = 100
                    reasons.append("精确命中")
                } else if title.hasPrefix(q) {
                    points = 78
                    reasons.append("前缀命中")
                } else if title.contains(q) {
                    points = 60
                    reasons.append("包含命中")
                } else {
                    if query.isLatin {
                        let py = PinyinMatcher.tokens(for: title)
                        if py.full.contains(q) || py.initials.contains(q) {
                            points = 45
                            reasons.append("拼音命中")
                        }
                    }
                    if points == 0, q.count >= 2, title.count >= 2 {
                        let similarity = dice(grams(title), query.tokens)
                        let close = distance(title, q, limit: 1) <= 1
                        if close || similarity >= 0.45 {
                            points = close ? 50 : 25 + 25 * similarity
                            reasons.append("模糊匹配")
                        }
                    }
                }
                func containsQuery(_ value: String) -> Bool {
                    let text = TraditionalChineseNormalizer.toSimplified(value).lowercased()
                    if text.contains(q) { return true }
                    return text.contains(where: \.isWhitespace) && text.filter { !$0.isWhitespace }.contains(q)
                }
                if item.actors.contains(where: containsQuery) || item.tags.contains(where: containsQuery)
                    || item.author.map(containsQuery) == true {
                    points += 35
                    reasons.append("演员/标签命中")
                }
            }
            match = points
            highlights = reasons
        }

        func quality(pinned: Set<String>, health: Double) -> Double {
            var points = health * 0.12
            if pinned.contains(item.source.rawValue) { points += 12 }
            if !item.cover.isEmpty { points += 8 }
            if item.episodeCount > 0 { points += min(10, log1p(Double(item.episodeCount))) }
            return points
        }
    }

    static func relevanceScore(item: HGSeries, query: String, pinned: Set<String>,
                               healthScore: Double) -> (score: Double, highlights: [String]) {
        let candidate = Candidate(item, query: Query(query))
        return (candidate.match + candidate.quality(pinned: pinned, health: healthScore), candidate.highlights)
    }

    // Keep the exact buckets intact. A newly arriving cast list or a change of
    // filter can disqualify a fuzzy merge that was plausible on an earlier page.
    fileprivate struct Index: Sendable {
        private var buckets: [String: [Candidate]] = [:]
        private var seen = Set<String>()
        private var postings: [Substring: [String]] = [:]
        private var neighbors: [String: [String]] = [:]
        private var sizes: [String: Int] = [:]

        mutating func insert(_ candidate: Candidate) -> Bool {
            guard seen.insert(candidate.item.id).inserted else { return false }
            let key = candidate.key
            if buckets[key] == nil {
                // Count shared grams only for titles with an actual overlap.
                let tokens = grams(key)
                var overlaps: [String: Int] = [:]
                for token in tokens {
                    for other in postings[token] ?? [] { overlaps[other, default: 0] += 1 }
                    postings[token, default: []].append(key)
                }
                sizes[key] = tokens.count
                for (other, count) in overlaps {
                    let similarity = 2 * Double(count) / Double(tokens.count + (sizes[other] ?? 0))
                    guard similarity >= 0.84, Self.parts(key) == Self.parts(other) else { continue }
                    neighbors[key, default: []].append(other)
                    neighbors[other, default: []].append(key)
                }
            }
            buckets[key, default: []].append(candidate)
            return true
        }

        // normalizeTitle has already converted 第一季 and Season 1 to 第1季.
        // Preserve numbered sequels and years too, including unspaced S01/S02.
        private static func parts(_ key: String) -> [Substring] {
            key.split(whereSeparator: { !$0.isNumber })
        }

        private static func compatible(_ a: [Candidate], _ b: [Candidate]) -> Bool {
            let left = a.map(\.item.episodeCount).max() ?? 0
            let right = b.map(\.item.episodeCount).max() ?? 0
            if left > 0, right > 0, abs(left - right) > max(2, max(left, right) / 10) { return false }
            func actors(_ entries: [Candidate]) -> Set<String> {
                Set(entries.flatMap(\.item.actors).map { canonicalKey($0) }.filter { !$0.isEmpty })
            }
            let cast = actors(a)
            guard !cast.isEmpty else { return true }
            let other = actors(b)
            return other.isEmpty || !cast.isDisjoint(with: other)
        }

        func ranked(pinned: Set<String>, health: [String: Double], sort: SearchSortMode,
                    filter: SearchTypeFilter) -> [RankedSearchGroup] {
            var remaining = buckets
            if filter != .all {
                remaining = buckets.compactMapValues { entries in
                    let included = entries.filter { filter.matches($0.item) }
                    return included.isEmpty ? nil : included
                }
            }
            var output: [RankedSearchGroup] = []
            // Stable representatives independent of network completion order.
            for key in remaining.keys.sorted() {
                if Task.isCancelled { return [] }
                guard var entries = remaining.removeValue(forKey: key) else { continue }
                if let similar = neighbors[key] {
                    for other in similar.sorted() {
                        guard let matches = remaining[other], Self.compatible(entries, matches) else { continue }
                        entries += matches
                        remaining.removeValue(forKey: other)
                    }
                }
                let ranked = entries.map { entry in
                    (entry, entry.quality(pinned: pinned, health: health[entry.item.source.rawValue] ?? 0))
                }.sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return lhs.0.item.id < rhs.0.item.id
                }
                guard let best = ranked.max(by: { $0.0.match + $0.1 < $1.0.match + $1.1 }) else { continue }
                var highlights = best.0.highlights
                var score = best.0.match + best.1
                let items = ranked.map { $0.0.item }
                let distinctSourceCount = Set(items.map(\.source)).count
                if distinctSourceCount >= 2 {
                    score += min(18, Double(distinctSourceCount - 1) * 6)
                    highlights.append("多源共振")
                }
                output.append(RankedSearchGroup(key: key, canonicalTitle: key, items: items,
                                                relevanceScore: score, matchHighlights: highlights))
            }
            return output.sorted { lhs, rhs in
                switch sort {
                case .relevance: break
                case .sources:
                    if lhs.sourceCount != rhs.sourceCount { return lhs.sourceCount > rhs.sourceCount }
                case .episodes:
                    let l = lhs.items.map(\.episodeCount).max() ?? 0
                    let r = rhs.items.map(\.episodeCount).max() ?? 0
                    if l != r { return l > r }
                case .newest:
                    let l = lhs.items.map(\.onlineTime).max() ?? 0
                    let r = rhs.items.map(\.onlineTime).max() ?? 0
                    if l != r { return l > r }
                    let a = lhs.items.contains(where: \.isNew), b = rhs.items.contains(where: \.isNew)
                    if a != b { return a }
                }
                if lhs.relevanceScore != rhs.relevanceScore { return lhs.relevanceScore > rhs.relevanceScore }
                return lhs.key < rhs.key
            }
        }
    }

    static func groupAndRank(_ items: [HGSeries], query: String, pinnedSourceRawValues: Set<String> = [],
                             healthScores: [String: Double] = [:], sort: SearchSortMode = .relevance,
                             typeFilter: SearchTypeFilter = .all) -> [RankedSearchGroup] {
        let query = Query(query)
        var index = Index()
        for item in items where typeFilter.matches(item) {
            _ = index.insert(Candidate(item, query: query))
        }
        return index.ranked(pinned: pinnedSourceRawValues, health: healthScores, sort: sort, filter: .all)
    }
}

enum LocalLibraryIndex {
    @MainActor static func instantMatches(query: String, limit: Int = 8) -> [HGSeries] {
        let request = SmartSearchRanker.Query(query)
        guard !request.key.isEmpty, limit > 0 else { return [] }
        let library = LibraryStore.shared
        let pinned = Set(SourceGate.shared.pinnedSearchSources)
        var seen = Set<String>()
        var hits: [(item: HGSeries, score: Double)] = []
        for item in library.favorites + library.continueWatching.map(\.series) where seen.insert(item.id).inserted {
            let candidate = SmartSearchRanker.Candidate(item, query: request)
            guard candidate.match > 0 else { continue }
            hits.append((item, candidate.match + candidate.quality(pinned: pinned, health: 0)))
        }
        return hits.sorted { $0.score > $1.score }.prefix(limit).map(\.item)
    }
}

// Per-source continuation state is part of a cached search. A global hasMore
// flag alone cannot tell which plugins still have pages, or their cursors.
private struct SearchPage: Sendable {
    var number = 1
    var cursor: String?
}

private struct SearchSnapshot: Sendable {
    let groups: [RankedSearchGroup]
    let flatItems: [HGSeries]
    let next: [DramaSource: SearchPage]
    let health: [String: Double]
    let pinned: Set<String>
    let sort: SearchSortMode
    let filter: SearchTypeFilter
}

actor SearchResultCache {
    static let shared = SearchResultCache()

    struct CachedEntry: Sendable {
        let items: [HGSeries]
        let statuses: [SourceSearchStatus]
        let hasMore: Bool
        let savedAt: Date
    }

    private var records: [String: (entry: CachedEntry, snapshot: SearchSnapshot?)] = [:]
    private let ttl: TimeInterval = 300
    private let capacity = 64

    func get(key: String) -> CachedEntry? {
        guard let record = records[key] else { return nil }
        guard Date().timeIntervalSince(record.entry.savedAt) < ttl else {
            records.removeValue(forKey: key)
            return nil
        }
        return record.entry
    }

    fileprivate func restore(key: String) -> (CachedEntry, SearchSnapshot)? {
        guard let entry = get(key: key), let snapshot = records[key]?.snapshot else { return nil }
        return (entry, snapshot)
    }

    func put(key: String, entry: CachedEntry) {
        put(key: key, entry: entry, snapshot: nil)
    }

    fileprivate func put(key: String, entry: CachedEntry, snapshot: SearchSnapshot?) {
        guard !Task.isCancelled else { return }
        records[key] = (entry, snapshot)
        if records.count > capacity,
           let oldest = records.min(by: { $0.value.entry.savedAt < $1.value.entry.savedAt }) {
            records.removeValue(forKey: oldest.key)
        }
    }

    func clear() { records.removeAll() }
}

// One worker per query. Pages only append, so a cancelled sort can leave
// its indexed prefix in place for the next batch or filter change.
private actor SearchIndexWorker {
    private var index = SmartSearchRanker.Index()
    private var indexedCount = 0

    func rank(_ items: [HGSeries], keyword: String, pinned: Set<String>, health: [String: Double],
              sort: SearchSortMode, filter: SearchTypeFilter) -> ([RankedSearchGroup], [HGSeries])? {
        guard !Task.isCancelled else { return nil }
        if indexedCount < items.count {
            let query = SmartSearchRanker.Query(keyword)
            for item in items.dropFirst(indexedCount) {
                guard !Task.isCancelled else { return nil }
                _ = index.insert(.init(item, query: query))
                indexedCount += 1
            }
        }
        let groups = index.ranked(pinned: pinned, health: health, sort: sort, filter: filter)
        guard !Task.isCancelled else { return nil }
        return (groups, groups.flatMap(\.items))
    }

    func ordered(_ requests: [SourceRequest], pinned: Set<String>,
                 metrics: [String: HostHealthMetric]) -> [SourceRequest] {
        let now = Date()
        return requests.map { request in
            let metric = metrics[request.source.siteHost.lowercased()]
            let score = metric?.score ?? 75
            let tier: Int
            if pinned.contains(request.source.rawValue) {
                tier = 0
            } else if let metric, metric.successCount > 0 || metric.failureCount > 0 {
                let degraded = (metric.circuitOpenUntil ?? .distantPast) > now
                    || metric.consecutiveFailures > 0 || score < 75
                tier = degraded ? 3 : 1
            } else {
                tier = 2
            }
            return (request, tier, score, metric?.ewmaLatencyMs ?? 0)
        }.sorted { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            if a.2 != b.2 { return a.2 > b.2 }
            return a.3 < b.3
        }.map { $0.0 }
    }
}

// Deduplicate off the main actor independently of any in-flight ranking.
// Seed lazily so restoring a cached page is just a copy of its arrays.
private actor SearchPageDeduplicator {
    private var seen = Set<String>()
    private var previous: [HGSeries]

    init(previous: [HGSeries]) { self.previous = previous }

    func unique(_ response: SourceRequest.Response) -> SourceRequest.Response {
        guard !response.items.isEmpty else { return response }
        if !previous.isEmpty {
            seen = Set(previous.map(\.id))
            previous = []
        }
        var result = response
        result.items = response.items.filter { seen.insert($0.id).inserted }
        // Stop providers that repeat an entire page without advancing.
        if result.items.isEmpty && result.next?.cursor == nil { result.next = nil }
        return result
    }
}

private struct SourceRequest: Sendable {
    let source: DramaSource
    let page: SearchPage
    let keyword: String
    let timeout: TimeInterval
    let single: Bool
    let registry: SourceHealthRegistry
    let fetchPage: (@Sendable (DramaSource, String, Int, String?) async throws -> HGPage)?

    struct Response: Sendable {
        let status: SourceSearchStatus
        var items: [HGSeries] = []
        var next: SearchPage?
        var health: Double = 0
        var error: Error?
    }

    private func fetch() async throws -> HGPage {
        try Task.checkCancellation()
        if let fetchPage { return try await fetchPage(source, keyword, page.number, page.cursor) }
        if source.pluginID != nil {
            return try await JSVideoProvider(source: source).search(keyword, page: page.number, cursor: page.cursor)
        }
        if source == .hongguo {
            return try await HongguoClient.shared.search(keyword, cursor: page.cursor)
        }
        if source == .huangguo {
            let items = try await HuangguoClient.shared.search(keyword)
            return HGPage(items: items, hasMore: false)
        }
        guard let provider = Sites.provider(source) else { throw ProviderError.unsupported(source.label) }
        return try await provider.search(keyword, page: page.number)
    }

    // A nested task group would wait for its cancelled children on scope exit.
    // Some JS providers ignore cancellation. Consume just the first event and
    // detach their lifetime from the bounded group that drives the search.
    private func firstResult() async -> Result<HGPage, Error>? {
        let events = AsyncStream<Result<HGPage, Error>>(bufferingPolicy: .bufferingOldest(1)) { continuation in
            let request = Task {
                do {
                    let page = try await fetch()
                    continuation.yield(.success(page))
                } catch {
                    continuation.yield(.failure(error))
                }
                continuation.finish()
            }
            let deadline = Task {
                do { try await Task.sleep(for: .seconds(timeout)) }
                catch { return }
                continuation.yield(.failure(URLError(.timedOut)))
                continuation.finish()
            }
            continuation.onTermination = { _ in
                request.cancel()
                deadline.cancel()
            }
        }
        var iterator = events.makeAsyncIterator()
        return await iterator.next()
    }

    func run() async -> Response? {
        guard !Task.isCancelled else { return nil }
        let host = source.siteHost
        if !single, await registry.isCircuitOpen(host: host) {
            return Response(status: SourceSearchStatus(source: source, state: .circuitOpen))
        }
        let started = DispatchTime.now().uptimeNanoseconds
        guard !Task.isCancelled, let result = await firstResult(), !Task.isCancelled else { return nil }
        let latency = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
        switch result {
        case .success(let value):
            await registry.recordSuccess(host: host, latencyMs: latency)
            let state = SourceSearchStatus.State.success(count: value.items.count, latencyMs: Int(latency))
            var response = Response(status: SourceSearchStatus(source: source, state: state))
            if value.hasMore, value.nextCursor == nil || value.nextCursor != page.cursor {
                response.next = SearchPage(number: page.number + 1, cursor: value.nextCursor)
            }
            response.items = value.items
            response.health = await registry.score(for: host)
            return response
        case .failure(let error):
            await registry.recordFailure(host: host)
            let state: SourceSearchStatus.State = (error as? URLError)?.code == .timedOut
                ? .timeout : .failed(error.localizedDescription)
            return Response(status: SourceSearchStatus(source: source, state: state), error: error)
        }
    }
}

@MainActor final class StreamingSearchSession: ObservableObject {
    @Published private(set) var groups: [RankedSearchGroup] = []
    @Published private(set) var flatItems: [HGSeries] = []
    @Published private(set) var localHits: [HGSeries] = []
    @Published private(set) var sourceStatuses: [SourceSearchStatus] = []
    @Published private(set) var isSearching: Bool = false
    @Published private(set) var isLoadingMore: Bool = false
    @Published private(set) var hasMore: Bool = false
    @Published private(set) var completedCount: Int = 0
    @Published private(set) var totalSources: Int = 0
    @Published private(set) var elapsedMs: Int = 0
    @Published private(set) var fromCache: Bool = false
    @Published private(set) var error: Error? = nil
    @Published var sortMode: SearchSortMode = .relevance
    @Published var typeFilter: SearchTypeFilter = .all

    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var keyword = ""
    private var cacheKey = ""
    private var timeout: TimeInterval = 5.5
    private var explicitSingle = false
    private var pendingLoadMore = false
    private var started = DispatchTime.now()
    private var allItems: [HGSeries] = []
    private var next: [DramaSource: SearchPage] = [:]
    private var health: [String: Double] = [:]
    private var worker = SearchIndexWorker()
    private var positions: [DramaSource: Int] = [:]
    private var batch: [SourceRequest.Response] = []
    private var flushTask: Task<Void, Never>?
    private var rankTask: Task<Void, Never>?
    private let registry: SourceHealthRegistry
    private let fetchPage: (@Sendable (DramaSource, String, Int, String?) async throws -> HGPage)?

    init(registry: SourceHealthRegistry = .shared,
         fetchPage: (@Sendable (DramaSource, String, Int, String?) async throws -> HGPage)? = nil) {
        self.registry = registry
        self.fetchPage = fetchPage
    }

    deinit {
        task?.cancel()
        flushTask?.cancel()
        rankTask?.cancel()
    }

    func start(query: String, sources: [DramaSource], scopeKey: String,
               perSourceTimeout: TimeInterval = 5.5, forceRefresh: Bool = false) {
        cancel()
        started = .now()
        keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<DramaSource>()
        let targets = keyword.isEmpty ? [] : sources.filter { seen.insert($0).inserted }
        explicitSingle = targets.count == 1 && scopeKey != "all" && !scopeKey.hasPrefix("folder:")
        timeout = perSourceTimeout.isFinite ? max(0, perSourceTimeout) : 5.5
        if explicitSingle && perSourceTimeout == 5.5 { timeout = 12 }
        let components = [scopeKey, keyword] + targets.map(\.rawValue)
        cacheKey = components.map { "\($0.utf8.count):\($0)" }.joined()
        localHits = LocalLibraryIndex.instantMatches(query: keyword)
        groups = []
        allItems = []
        flatItems = []
        worker = SearchIndexWorker()
        positions = Dictionary(uniqueKeysWithValues: targets.enumerated().map { ($0.element, $0.offset) })
        health = [:]
        next = [:]
        fromCache = false
        error = nil
        elapsedMs = 0
        hasMore = false
        completedCount = 0
        totalSources = targets.count
        sourceStatuses = targets.map { SourceSearchStatus(source: $0, state: .pending) }
        guard !targets.isEmpty else { return }
        isSearching = true
        run(targets.map { request(for: $0, page: SearchPage()) }, checkCache: !forceRefresh)
    }

    func loadMore() {
        guard !isLoadingMore, hasMore, !next.isEmpty else { return }
        // A short first batch can expose the last grid cell while other
        // providers are still pending. Coalesce its onAppear requests.
        if isSearching {
            pendingLoadMore = true
            return
        }
        let requests = sourceStatuses.compactMap { status in
            next[status.source].map { request(for: status.source, page: $0) }
        }
        guard !requests.isEmpty else { return }
        started = .now()
        isLoadingMore = true
        fromCache = false
        error = nil
        elapsedMs = 0
        sourceStatuses = sourceStatuses.map { status in
            next[status.source] == nil ? status : SourceSearchStatus(source: status.source, state: .pending)
        }
        completedCount = totalSources - requests.count
        run(requests, checkCache: false)
    }

    func applyFiltersAndSort() {
        rankTask?.cancel()
        let pinned = Set(SourceGate.shared.pinnedSearchSources)
        rankTask = Task(priority: .userInitiated) { [weak self, worker, allItems, keyword, health, sortMode, typeFilter] in
            guard let result = await worker.rank(allItems, keyword: keyword, pinned: pinned, health: health,
                                                 sort: sortMode, filter: typeFilter),
                  !Task.isCancelled, let self else { return }
            self.groups = result.0
            self.flatItems = result.1
            self.rankTask = nil
            // Let the first hits render even if more batches arrived while ranking.
            if self.allItems.count != allItems.count { self.applyFiltersAndSort() }
        }
    }

    func stopSearching() {
        // Preserve even the responses waiting for the next UI tick.
        let needsRanking = rankTask != nil || !batch.isEmpty
        flush(rank: false)
        cancel()
        next = [:]
        hasMore = false
        sourceStatuses = sourceStatuses.map { status in
            guard case .pending = status.state else { return status }
            return SourceSearchStatus(source: status.source, state: .failed("已停止"))
        }
        if needsRanking { applyFiltersAndSort() }
    }

    func cancel() {
        generation = UUID()
        flushTask?.cancel()
        flushTask = nil
        batch.removeAll()
        rankTask?.cancel()
        rankTask = nil
        task?.cancel()
        task = nil
        pendingLoadMore = false
        isSearching = false
        isLoadingMore = false
    }

    func clear() {
        cancel()
        groups = []
        flatItems = []
        localHits = []
        sourceStatuses = []
        allItems = []
        worker = SearchIndexWorker()
        positions = [:]
        health = [:]
        next = [:]
        hasMore = false
        fromCache = false
        error = nil
        elapsedMs = 0
        completedCount = 0
        totalSources = 0
    }

    private func request(for source: DramaSource, page: SearchPage) -> SourceRequest {
        SourceRequest(source: source, page: page, keyword: keyword, timeout: timeout, single: explicitSingle,
                      registry: registry, fetchPage: fetchPage)
    }

    private var milliseconds: Int {
        Int((DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
    }

    private func restore(_ entry: SearchResultCache.CachedEntry, _ snapshot: SearchSnapshot) {
        allItems = entry.items
        sourceStatuses = entry.statuses
        completedCount = totalSources
        next = snapshot.next
        health = snapshot.health
        hasMore = entry.hasMore
        rankTask?.cancel()
        rankTask = nil
        fromCache = true
        elapsedMs = milliseconds
        task = nil
        let pinned = Set(SourceGate.shared.pinnedSearchSources)
        if snapshot.sort == sortMode, snapshot.filter == typeFilter, snapshot.pinned == pinned {
            groups = snapshot.groups
            flatItems = snapshot.flatItems
            isSearching = false
        } else {
            isSearching = true
            let token = generation
            rankTask = Task(priority: .userInitiated) { [weak self, worker, allItems, keyword, health, sortMode, typeFilter] in
                guard let result = await worker.rank(allItems, keyword: keyword, pinned: pinned, health: health,
                                                     sort: sortMode, filter: typeFilter),
                      !Task.isCancelled, let self, self.generation == token else { return }
                self.groups = result.0
                self.flatItems = result.1
                self.rankTask = nil
                self.isSearching = false
            }
        }
    }

    private func receive(_ response: SourceRequest.Response) {
        batch.append(response)
        if (allItems.isEmpty && !response.items.isEmpty) || batch.count >= 4 {
            flush()
        } else if flushTask == nil {
            flushTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                self?.flush()
            }
        }
    }

    private func flush(rank: Bool = true) {
        flushTask?.cancel()
        flushTask = nil
        guard !batch.isEmpty else { return }
        var statuses = sourceStatuses
        let previousCount = allItems.count
        for response in batch {
            let source = response.status.source
            guard let position = positions[source] else { continue }
            statuses[position] = response.status
            health[source.rawValue] = response.health
            allItems.append(contentsOf: response.items)
            next[source] = response.next
        }
        sourceStatuses = statuses
        completedCount += batch.count
        batch.removeAll(keepingCapacity: true)
        elapsedMs = milliseconds
        hasMore = !next.isEmpty
        if rank && rankTask == nil && previousCount != allItems.count { applyFiltersAndSort() }
    }

    private func run(_ requests: [SourceRequest], checkCache: Bool) {
        let token = generation
        let key = cacheKey
        let pinned = Set(SourceGate.shared.pinnedSearchSources)
        let deduplicator = SearchPageDeduplicator(previous: allItems)
        task = Task { [weak self, worker, registry] in
            if checkCache, let (entry, snapshot) = await SearchResultCache.shared.restore(key: key) {
                guard self?.generation == token, !Task.isCancelled else { return }
                self?.restore(entry, snapshot)
                return
            }
            guard self?.generation == token, !Task.isCancelled else { return }
            let ordered: [SourceRequest]
            if requests.first?.single == true {
                ordered = requests
            } else {
                let metrics = await registry.snapshot()
                ordered = await worker.ordered(requests, pinned: pinned, metrics: metrics)
            }
            guard !Task.isCancelled else { return }
            let process = ProcessInfo.processInfo
            let maxConcurrent = (process.isLowPowerModeEnabled ||
                process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue) ? 3 : 6
            var firstError: Error?
            var succeeded = false
            await withTaskGroup(of: SourceRequest.Response?.self) { group in
                var pending = ordered.makeIterator()
                for _ in 0..<min(maxConcurrent, ordered.count) {
                    if let request = pending.next() { group.addTask { await request.run() } }
                }
                for await response in group {
                    guard !Task.isCancelled, self?.generation == token else {
                        group.cancelAll()
                        break
                    }
                    if let request = pending.next() { group.addTask { await request.run() } }
                    guard let response else { continue }
                    if case .success = response.status.state { succeeded = true }
                    if firstError == nil { firstError = response.error }
                    let unique = await deduplicator.unique(response)
                    guard !Task.isCancelled, self?.generation == token else { break }
                    self?.receive(unique)
                }
            }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            self.flush()
            // A filter change can replace the task while the final page is ranking.
            while let ranking = self.rankTask {
                await ranking.value
                guard self.generation == token, !Task.isCancelled else { return }
            }
            self.elapsedMs = self.milliseconds
            if succeeded {
                let entry = SearchResultCache.CachedEntry(items: self.allItems, statuses: self.sourceStatuses,
                                                          hasMore: self.hasMore, savedAt: Date())
                let snapshot = SearchSnapshot(groups: self.groups, flatItems: self.flatItems,
                                              next: self.next, health: self.health,
                                              pinned: Set(SourceGate.shared.pinnedSearchSources),
                                              sort: self.sortMode, filter: self.typeFilter)
                await SearchResultCache.shared.put(key: key, entry: entry, snapshot: snapshot)
                guard self.generation == token, !Task.isCancelled else { return }
            } else {
                self.error = firstError ?? URLError(.cannotConnectToHost)
            }
            self.isSearching = false
            self.isLoadingMore = false
            self.task = nil
            if self.pendingLoadMore {
                self.pendingLoadMore = false
                self.loadMore()
            }
        }
    }
}
