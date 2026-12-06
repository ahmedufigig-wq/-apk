import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:share_plus/share_plus.dart';
import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

const green=Color(0xFF087F5B);
const arabicDigits='٠١٢٣٤٥٦٧٨٩';
String norm(String s)=>s.replaceAllMapped(RegExp('[٠-٩]'),(m)=>arabicDigits.indexOf(m.group(0)!).toString()).replaceAll('٬',',').replaceAll('،',',');
String numberText(Object? n)=>(n as num? ?? 0).toInt().toString();

Future<void> main()async{WidgetsFlutterBinding.ensureInitialized();await DB.db;runApp(const RootApp());}
class DB{
 static Database? _db;
 static Future<Database> get db async{
  if(_db!=null)return _db!;
  final root=await getDatabasesPath();
  _db=await openDatabase(p.join(root,'deyon_baqala.db'),version:1,onCreate:(d,v)async{
   await d.execute('CREATE TABLE customers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT,created_at TEXT)');
   await d.execute('CREATE TABLE entries(id INTEGER PRIMARY KEY AUTOINCREMENT,customer_id INTEGER NOT NULL,type TEXT NOT NULL,amount INTEGER NOT NULL,note TEXT,created_at TEXT NOT NULL)');
   await d.execute('CREATE INDEX entries_customer_idx ON entries(customer_id)');
  });
  return _db!;
 }
 static Future<List<Map<String,Object?>>> customers()async=>(await db).rawQuery("SELECT c.*,COALESCE(SUM(CASE WHEN e.type='debt' THEN e.amount ELSE -e.amount END),0) balance,COUNT(e.id) operations FROM customers c LEFT JOIN entries e ON e.customer_id=c.id GROUP BY c.id ORDER BY c.name");
 static Future<List<Map<String,Object?>>> history(int id)async=>(await db).query('entries',where:'customer_id=?',whereArgs:[id],orderBy:'created_at DESC');
 static Future<void> saveCustomer({int? id,required String name,required String phone})async{final d=await db;final v={'name':name.trim(),'phone':phone.trim()};if(id==null){await d.insert('customers',{...v,'created_at':DateTime.now().toIso8601String()});}else{await d.update('customers',v,where:'id=?',whereArgs:[id]);}}
 static Future<void> deleteCustomer(int id)async{final d=await db;await d.transaction((t)async{await t.delete('entries',where:'customer_id=?',whereArgs:[id]);await t.delete('customers',where:'id=?',whereArgs:[id]);});}
 static Future<void> saveEntry({int? id,required int customerId,required String type,required int amount,required String note,DateTime? date})async{final d=await db;final v={'customer_id':customerId,'type':type,'amount':amount,'note':note,'created_at':(date??DateTime.now()).toIso8601String()};if(id==null){await d.insert('entries',v);}else{await d.update('entries',v,where:'id=?',whereArgs:[id]);}}
 static Future<void> deleteEntry(int id)async=>(await db).delete('entries',where:'id=?',whereArgs:[id]);
 static Future<Map<String,int>> totals()async{final d=await db;final r=(await d.rawQuery("SELECT COALESCE(SUM(CASE WHEN type='debt' THEN amount ELSE 0 END),0) debts,COALESCE(SUM(CASE WHEN type='payment' THEN amount ELSE 0 END),0) payments,COUNT(*) ops FROM entries")).first;final c=(await d.rawQuery('SELECT COUNT(*) n FROM customers')).first;return {'debts':(r['debts'] as num).toInt(),'payments':(r['payments'] as num).toInt(),'ops':(r['ops'] as num).toInt(),'customers':(c['n'] as num).toInt()};}
 static Future<List<Map<String,Object?>>> report(DateTime a,DateTime b)async=>(await db).rawQuery('SELECT c.name,e.type,e.amount,e.note,e.created_at FROM entries e JOIN customers c ON c.id=e.customer_id WHERE e.created_at>=? AND e.created_at<=? ORDER BY e.created_at DESC',[a.toIso8601String(),b.toIso8601String()]);
 static Future<String> backup()async{final d=await db;return const JsonEncoder.withIndent('  ').convert({'format':'deyon-baqala-backup','version':1,'customers':await d.query('customers'),'entries':await d.query('entries')});}
 static Future<void> restore(String raw)async{final data=jsonDecode(raw) as Map<String,dynamic>;if(data['format']!='deyon-baqala-backup'||data['customers'] is! List||data['entries'] is! List)throw const FormatException('ملف النسخة غير صالح');final d=await db;await d.transaction((t)async{await t.delete('entries');await t.delete('customers');for(final x in data['customers']){await t.insert('customers',Map<String,Object?>.from(x as Map),conflictAlgorithm:ConflictAlgorithm.replace);}for(final x in data['entries']){await t.insert('entries',Map<String,Object?>.from(x as Map),conflictAlgorithm:ConflictAlgorithm.replace);}});}
}
class RootApp extends StatefulWidget{const RootApp({super.key});@override State<RootApp> createState()=>_RootState();}
class _RootState extends State<RootApp>{ThemeMode mode=ThemeMode.system;@override Widget build(BuildContext context)=>MaterialApp(title:'ديون البقالة',debugShowCheckedModeBanner:false,locale:const Locale('ar'),supportedLocales:const [Locale('ar'),Locale('en')],localizationsDelegates:GlobalMaterialLocalizations.delegates,themeMode:mode,theme:ThemeData(useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:green),scaffoldBackgroundColor:const Color(0xFFFFF9E9)),darkTheme:ThemeData(useMaterial3:true,brightness:Brightness.dark,colorScheme:ColorScheme.fromSeed(seedColor:green,brightness:Brightness.dark)),home:LedgerHome(onTheme:(v)=>setState(()=>mode=v)));}
class LedgerHome extends StatefulWidget{const LedgerHome({super.key,required this.onTheme});final ValueChanged<ThemeMode> onTheme;@override State<LedgerHome> createState()=>_HomeState();}
class _HomeState extends State<LedgerHome>{
 int tab=0,filter=0;List<Map<String,Object?>> people=[];Map<String,int> sums={};final search=TextEditingController();final speech=stt.SpeechToText();bool listening=false,confirmVoice=true;String currency='ريال يمني',voiceLocale='ar',recent='لا توجد عمليات بعد';
 @override void initState(){super.initState();reload();loadPrefs();}
 Future<void> loadPrefs()async{final p=await SharedPreferences.getInstance();if(!mounted)return;setState((){currency=p.getString('currency')??'ريال يمني';voiceLocale=p.getString('voiceLocale')??'ar';confirmVoice=p.getBool('confirmVoice')??true;});final t=p.getInt('theme')??0;widget.onTheme(t==1?ThemeMode.light:t==2?ThemeMode.dark:ThemeMode.system);}
 Future<void> reload()async{final c=await DB.customers(),t=await DB.totals();if(mounted)setState((){people=c;sums=t;});}
 String money(Object? v)=>numberText(v)+' '+currency;
 void toast(String s)=>ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));
 Future<void> startVoice()async{if(!await speech.initialize()){toast('التعرف الصوتي غير متاح');return;}setState(()=>listening=true);await speech.listen(localeId:voiceLocale,listenFor:const Duration(seconds:15),pauseFor:const Duration(seconds:3),onResult:(r){if(r.finalResult){speech.stop();if(mounted)setState(()=>listening=false);processVoice(r.recognizedWords);}});}
 (String,int)? parseArabic(String input){
  String clean(String value){
    return value
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'),'')
      .replaceAll('أ','ا').replaceAll('إ','ا').replaceAll('آ','ا')
      .replaceAll('ى','ي')
      .replaceAll('٬',',').replaceAll('،',',')
      .replaceAll(RegExp(r'ريالات?|ريال|جنيه|دولار|فقط'),' ')
      .replaceAll(RegExp(r'[^0-9,\\sء-ي]'),' ')
      .replaceAll(RegExp(r'\\s+'),' ').trim();
  }
  final s=clean(norm(input));
  final digit=RegExp(r'[0-9][0-9,]*').firstMatch(s);
  if(digit!=null){
    final amount=int.tryParse(digit.group(0)!.replaceAll(',',''))??0;
    final name=s.substring(0,digit.start).trim();
    if(amount>0&&name.isNotEmpty)return(name,amount);
  }
  const units={
   'صفر':0,'واحد':1,'واحده':1,'احد':1,'احدي':1,'اثنين':2,'اثنان':2,'اتنين':2,'ثنين':2,
   'ثلاثه':3,'ثلاثة':3,'ثلاث':3,'اربعه':4,'اربعة':4,'اربع':4,'خمسه':5,'خمسة':5,'خمس':5,'سته':6,'ستة':6,'ست':6,
   'سبعه':7,'سبعة':7,'ثمانيه':8,'ثمانية':8,'ثمان':8,'تسعه':9,'تسعة':9,'عشره':10,'عشرة':10,'عشر':10,
   'احدعشر':11,'اثناعشر':12,'اثني عشر':12,'ثلاثه عشر':13,'اربعه عشر':14,
   'خمسه عشر':15,'سته عشر':16,'سبعه عشر':17,'ثمانيه عشر':18,'تسعه عشر':19,
   'عشرين':20,'عشرون':20,'ثلاثين':30,'ثلاثون':30,'اربعين':40,'خمسين':50,
   'ستين':60,'سبعين':70,'ثمانين':80,'تسعين':90,
   'مئه':100,'ميه':100,'مائه':100,'مئتين':200,'مائتين':200,'ميتين':200,
   'ثلاثمئه':300,'ثلاثمائه':300,'اربعمئه':400,'اربعمائه':400,'خمسمئه':500,
   'خمسمائه':500,'ستمئه':600,'سبعمئه':700,'ثمانمئه':800,'تسعمئه':900,
   'الف':1000,'الفين':2000,'الفان':2000,'الاف':1000,'مليون':1000000,'مليونين':2000000
  };
  final words=s.split(' ');
  int first=-1,total=0,current=0;bool found=false;
  for(var i=0;i<words.length;i++){
    var w=words[i].replaceAll(',','');
    if(w=='و')continue;
    if(units.containsKey(w)){
      if(first<0)first=i;
      found=true;
      final v=units[w]!;
      if(v==1000||v==1000000){
        total+=(current==0?1:current)*v;current=0;
      }else if(v>=100){current+=v;}
      else{current+=v;}
      continue;
    }
    if(found)break;
  }
  final amount=total+current;
  if(first>=0&&amount>0){
    final name=words.take(first).join(' ').trim();
    if(name.isNotEmpty)return(name,amount);
  }
  return null;
 }
 Future<void> processVoice(String words)async{final parsed=parseArabic(words);if(parsed==null){toast('لم أحدد الاسم والمبلغ. مثال: أبو محمد خمسة آلاف');return;}final name=TextEditingController(text:parsed.$1),amount=TextEditingController(text:parsed.$2.toString());if(confirmVoice){final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('تأكيد تسجيل الدين'),content:Column(mainAxisSize:MainAxisSize.min,children:[Text('النص المسموع: '+words),TextField(controller:name,decoration:const InputDecoration(labelText:'اسم العميل')),TextField(controller:amount,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'المبلغ'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأكيد'))]));if(ok!=true)return;}await recordVoice(name.text,int.tryParse(norm(amount.text))??0,words);}
 Future<void> recordVoice(String name,int amount,String words)async{if(name.trim().isEmpty||amount<=0){toast('أدخل اسماً ومبلغاً صحيحاً');return;}final found=people.where((x)=>x['name']==name.trim()).toList();int id;if(found.isNotEmpty){id=found.first['id'] as int;}else{id=await (await DB.db).insert('customers',{'name':name.trim(),'phone':'','created_at':DateTime.now().toIso8601String()});}await DB.saveEntry(customerId:id,type:'debt',amount:amount,note:'تسجيل صوتي: '+words);if(mounted)setState(()=>recent='تم تسجيل '+money(amount)+' للعميل '+name);await reload();toast('تم حفظ الدين');}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('ديون البقالة'),actions:[IconButton(onPressed:settings,icon:const Icon(Icons.settings)),IconButton(onPressed:reload,icon:const Icon(Icons.refresh))]),body:tab==0?home():tab==1?customerList():tab==2?summary():reports(),bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const [NavigationDestination(icon:Icon(Icons.mic),label:'الرئيسية'),NavigationDestination(icon:Icon(Icons.people),label:'العملاء'),NavigationDestination(icon:Icon(Icons.account_balance_wallet),label:'الإجمالي'),NavigationDestination(icon:Icon(Icons.assessment),label:'التقارير')]));
 Widget cards()=>GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,childAspectRatio:1.8,children:[metric('إجمالي الديون',sums['debts']),metric('إجمالي السداد',sums['payments']),metric('المتبقي',(sums['debts']??0)-(sums['payments']??0)),metric('عدد العملاء',sums['customers'],unit:'')]);
 Widget metric(String title,int? value,{String? unit})=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[Text(title),Text(numberText(value)+(unit??' '+currency),style:const TextStyle(fontWeight:FontWeight.bold,fontSize:19,color:green))])));
 Widget home()=>RefreshIndicator(onRefresh:reload,child:ListView(padding:const EdgeInsets.all(16),children:[cards(),const SizedBox(height:18),Center(child:Text(listening?'جاري الاستماع... تحدث الآن':'سجّل الدين بصوتك',style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold))),const SizedBox(height:14),Center(child:InkWell(onTap:()=>listening?speech.stop():startVoice(),child:CircleAvatar(radius:78,backgroundColor:listening?Colors.red:green,child:Icon(listening?Icons.graphic_eq:Icons.mic,size:68,color:Colors.white)))),const SizedBox(height:12),const Center(child:Text('مثال: أبو محمد خمسة آلاف أو أحمد 2500 ريال')),Card(child:ListTile(leading:const Icon(Icons.history),title:const Text('آخر عملية'),subtitle:Text(recent))),FilledButton.icon(onPressed:customerForm,icon:const Icon(Icons.person_add),label:const Text('إضافة عميل جديد')),const SizedBox(height:10),...people.take(5).map(personTile)]));
 Widget customerList()=>Column(children:[Padding(padding:const EdgeInsets.all(12),child:TextField(controller:search,onChanged:(_)=>setState((){}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'ابحث عن عميل',border:OutlineInputBorder()))),DropdownButton<int>(value:filter,items:const [DropdownMenuItem(value:0,child:Text('كل العملاء')),DropdownMenuItem(value:1,child:Text('الأعلى رصيداً')),DropdownMenuItem(value:2,child:Text('عليهم ديون')),DropdownMenuItem(value:3,child:Text('مسددون'))],onChanged:(v)=>setState(()=>filter=v??0)),Expanded(child:Builder(builder:(ctx){final list=people.where((x)=>(x['name'] as String).contains(search.text)).where((x)=>filter==0?true:filter==3?(x['balance'] as num)<=0:(x['balance'] as num)>0).toList();if(filter==1)list.sort((a,b)=>(b['balance'] as num).compareTo(a['balance'] as num));return list.isEmpty?const Center(child:Text('لا يوجد عملاء')):ListView(children:list.map(personTile).toList());}))]);
 Widget personTile(Map<String,Object?> c)=>Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person)),title:Text(c['name'] as String),subtitle:Text(numberText(c['operations'])+' حركة'),trailing:Text(money(c['balance']),style:const TextStyle(color:green,fontWeight:FontWeight.bold)),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>PersonPage(person:c,currency:currency))).then((_)=>reload())));
 Widget summary()=>ListView(padding:const EdgeInsets.all(16),children:[cards(),Text('إجمالي الحركات: '+numberText(sums['ops'])),Text('متوسط قيمة الحركة: '+numberText(((sums['debts']??0)/((sums['ops']??0)==0?1:sums['ops']!)).round()))]);
 Widget reports()=>ListView(padding:const EdgeInsets.all(16),children:[const Text('التقارير',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),for(final period in ['اليومي','الأسبوعي','الشهري'])Card(child:ListTile(title:Text('التقرير '+period),trailing:const Icon(Icons.picture_as_pdf),onTap:()=>makeReport(period))),Card(child:ListTile(title:const Text('تصدير CSV'),onTap:exportCsv)),Card(child:ListTile(title:const Text('نسخ احتياطي JSON'),onTap:backup)),Card(child:ListTile(title:const Text('استعادة نسخة JSON'),onTap:restore))]);
 Future<void> exportCsv()async{final rows=await DB.report(DateTime(2000),DateTime.now().add(const Duration(days:1)));final csv=const ListToCsvConverter().convert([['العميل','النوع','المبلغ','الملاحظة','التاريخ'],...rows.map((r)=>[r['name'],r['type']=='debt'?'دين':'سداد',r['amount'],r['note'],r['created_at']])]);await Share.share(csv,subject:'تقرير ديون البقالة');}
 Future<void> backup()async{await Share.share(await DB.backup(),subject:'نسخة احتياطية - ديون البقالة');}
 Future<void> restore()async{final f=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['json'],withData:true);if(f==null)return;try{final bytes=f.files.single.bytes??await File(f.files.single.path!).readAsBytes();await DB.restore(utf8.decode(bytes));await reload();toast('تمت الاستعادة');}catch(e){toast('تعذرت الاستعادة: '+e.toString());}}
 Future<void> makeReport(String period)async{final now=DateTime.now();final start=period=='اليومي'?DateTime(now.year,now.month,now.day):period=='الأسبوعي'?now.subtract(const Duration(days:7)):DateTime(now.year,now.month,1);final rows=await DB.report(start,now);int debts=0,payments=0;for(final r in rows){if(r['type']=='debt'){debts+=r['amount'] as int;}else{payments+=r['amount'] as int;}}final doc=pw.Document();doc.addPage(pw.MultiPage(build:(ctx)=>[pw.Header(level:0,child:pw.Text('Grocery Debt Report - '+period)),pw.Paragraph(text:'From '+start.toIso8601String()+' to '+now.toIso8601String()),pw.Paragraph(text:'Debts: '+debts.toString()+'  Payments: '+payments.toString()+'  Balance: '+(debts-payments).toString()),pw.Table.fromTextArray(headers:['Customer','Type','Amount','Date'],data:rows.map((r)=>[r['name'].toString(),r['type'].toString(),r['amount'].toString(),r['created_at'].toString().substring(0,10)]).toList())]));await Printing.sharePdf(bytes:await doc.save(),filename:'deyon-'+period+'.pdf');}
 Future<void> customerForm([Map<String,Object?>? c])async{final n=TextEditingController(text:(c?['name']??'').toString()),ph=TextEditingController(text:(c?['phone']??'').toString());await showDialog(context:context,builder:(ctx)=>AlertDialog(title:Text(c==null?'إضافة عميل':'تعديل العميل'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:n,decoration:const InputDecoration(labelText:'اسم العميل')),TextField(controller:ph,decoration:const InputDecoration(labelText:'الهاتف'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{if(n.text.trim().isEmpty)return;await DB.saveCustomer(id:c?['id'] as int?,name:n.text,phone:ph.text);if(ctx.mounted)Navigator.pop(ctx);await reload();},child:const Text('حفظ'))]));}
 Future<void> settings()async{final prefs=await SharedPreferences.getInstance();var cur=currency,loc=voiceLocale;var conf=confirmVoice;var theme=prefs.getInt('theme')??0;await showDialog(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,upd)=>AlertDialog(title:const Text('الإعدادات'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[DropdownButtonFormField<String>(value:cur,decoration:const InputDecoration(labelText:'العملة'),items:const [DropdownMenuItem(value:'ريال يمني',child:Text('ريال يمني')),DropdownMenuItem(value:'ريال سعودي',child:Text('ريال سعودي')),DropdownMenuItem(value:'دولار',child:Text('دولار'))],onChanged:(v)=>upd(()=>cur=v??cur)),DropdownButtonFormField<int>(value:theme,decoration:const InputDecoration(labelText:'المظهر'),items:const [DropdownMenuItem(value:0,child:Text('تلقائي')),DropdownMenuItem(value:1,child:Text('فاتح')),DropdownMenuItem(value:2,child:Text('داكن'))],onChanged:(v)=>upd(()=>theme=v??0)),DropdownButtonFormField<String>(value:loc,decoration:const InputDecoration(labelText:'لغة الصوت'),items:const [DropdownMenuItem(value:'ar',child:Text('العربية')),DropdownMenuItem(value:'ar-SA',child:Text('العربية السعودية')),DropdownMenuItem(value:'ar-EG',child:Text('العربية المصرية'))],onChanged:(v)=>upd(()=>loc=v??loc)),SwitchListTile(value:conf,title:const Text('تأكيد قبل حفظ التسجيل'),onChanged:(v)=>upd(()=>conf=v))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{await prefs.setString('currency',cur);await prefs.setString('voiceLocale',loc);await prefs.setBool('confirmVoice',conf);await prefs.setInt('theme',theme);if(mounted)setState((){currency=cur;voiceLocale=loc;confirmVoice=conf;});widget.onTheme(theme==1?ThemeMode.light:theme==2?ThemeMode.dark:ThemeMode.system);if(ctx.mounted)Navigator.pop(ctx);},child:const Text('حفظ'))]})));}
}
class PersonPage extends StatefulWidget{const PersonPage({super.key,required this.person,required this.currency});final Map<String,Object?> person;final String currency;@override State<PersonPage> createState()=>_PersonState();}
class _PersonState extends State<PersonPage>{
 List<Map<String,Object?>> rows=[];int balance=0;
 @override void initState(){super.initState();load();}
 Future<void> load()async{final x=await DB.history(widget.person['id'] as int);final b=x.fold<int>(0,(s,r)=>s+(r['type']=='debt'?1:-1)*(r['amount'] as int));if(mounted)setState((){rows=x;balance=b;});}
 Future<bool> ask(String s)async=>(await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(content:Text(s),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأكيد'))])))??false;
 Future<void> editCustomer()async{final n=TextEditingController(text:widget.person['name'] as String),ph=TextEditingController(text:(widget.person['phone']??'').toString());await showDialog(context:context,builder:(ctx)=>AlertDialog(title:const Text('تعديل العميل'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:n),TextField(controller:ph,decoration:const InputDecoration(labelText:'الهاتف'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{await DB.saveCustomer(id:widget.person['id'] as int,name:n.text,phone:ph.text);if(ctx.mounted)Navigator.pop(ctx);},child:const Text('حفظ'))]));}
 Future<void> editEntry([Map<String,Object?>? e,String initial='debt'])async{var type=(e?['type'] as String?) ?? initial;var date=DateTime.tryParse((e?['created_at']??'').toString())??DateTime.now();final a=TextEditingController(text:e==null?'':numberText(e['amount'])),note=TextEditingController(text:(e?['note']??'').toString());await showDialog(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,upd)=>AlertDialog(title:Text(e==null?'إضافة حركة':'تعديل الحركة'),content:Column(mainAxisSize:MainAxisSize.min,children:[DropdownButtonFormField<String>(value:type,items:const [DropdownMenuItem(value:'debt',child:Text('دين')),DropdownMenuItem(value:'payment',child:Text('سداد'))],onChanged:(v)=>upd(()=>type=v??type)),TextField(controller:a,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'المبلغ')),TextField(controller:note,decoration:const InputDecoration(labelText:'الملاحظة')),TextButton.icon(onPressed:()async{final d=await showDatePicker(context:ctx,initialDate:date,firstDate:DateTime(2000),lastDate:DateTime.now().add(const Duration(days:365)));if(d!=null)upd(()=>date=DateTime(d.year,d.month,d.day,date.hour,date.minute));},icon:const Icon(Icons.calendar_today),label:Text(date.toString().substring(0,10))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{final v=int.tryParse(norm(a.text))??0;if(v<=0)return;await DB.saveEntry(id:e?['id'] as int?,customerId:widget.person['id'] as int,type:type,amount:v,note:note.text,date:date);if(ctx.mounted)Navigator.pop(ctx);await load();},child:const Text('حفظ'))]})));}
 Future<void> deleteCustomer()async{if(await ask('حذف العميل وجميع حركاته؟')){await DB.deleteCustomer(widget.person['id'] as int);if(mounted)Navigator.pop(context);}}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.person['name'] as String),actions:[PopupMenuButton<String>(onSelected:(v){if(v=='edit')editCustomer();if(v=='delete')deleteCustomer();},itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('تعديل العميل')),PopupMenuItem(value:'delete',child:Text('حذف العميل'))])]),body:ListView(padding:const EdgeInsets.all(16),children:[Card(child:ListTile(title:const Text('الرصيد الحالي'),subtitle:Text(balance.toString()+' '+widget.currency,style:const TextStyle(fontSize:24,color:green,fontWeight:FontWeight.bold)))),Row(children:[Expanded(child:FilledButton(onPressed:()=>editEntry(null,'debt'),child:const Text('إضافة دين'))),const SizedBox(width:8),Expanded(child:OutlinedButton(onPressed:()=>editEntry(null,'payment'),child:const Text('تسجيل سداد')))]),const SizedBox(height:12),const Text('سجل الحركات',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),...rows.map((r)=>Card(child:ListTile(title:Text((r['type']=='debt'?'دين: ':'سداد: ')+numberText(r['amount'])+' '+widget.currency),subtitle:Text((r['note']??'').toString()+'\n'+r['created_at'].toString()),isThreeLine:true,trailing:PopupMenuButton<String>(onSelected:(v)async{if(v=='edit'){await editEntry(r);}else if(v=='delete'&&await ask('حذف الحركة؟')){await DB.deleteEntry(r['id'] as int);await load();}},itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('تعديل')),PopupMenuItem(value:'delete',child:Text('حذف'))]))))]));}
}
