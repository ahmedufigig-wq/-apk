import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:share_plus/share_plus.dart';
import 'package:csv/csv.dart';

const green=Color(0xFF087F5B);
Future<void> main() async { WidgetsFlutterBinding.ensureInitialized(); await Store.db; runApp(const App()); }

class Store {
  static Database? _database;
  static Future<Database> get db async {
    if(_database!=null)return _database!;
    final dir=await getDatabasesPath();
    _database=await openDatabase(p.join(dir,'deyon_baqala.db'),version:1,onCreate:(d,v)async{
      await d.execute('CREATE TABLE customers(id INTEGER PRIMARY KEY AUTOINCREMENT,name TEXT NOT NULL,phone TEXT)');
      await d.execute('CREATE TABLE entries(id INTEGER PRIMARY KEY AUTOINCREMENT,customer_id INTEGER,type TEXT,amount INTEGER,note TEXT,created_at TEXT)');
    });
    return _database!;
  }
  static Future<List<Map<String,Object?>>> customers() async => (await db).rawQuery("SELECT c.*,COALESCE(SUM(CASE WHEN e.type='debt' THEN e.amount ELSE -e.amount END),0) balance,COUNT(e.id) operations FROM customers c LEFT JOIN entries e ON e.customer_id=c.id GROUP BY c.id ORDER BY c.name");
  static Future<void> customer(String n,String phone) async => (await db).insert('customers',{'name':n,'phone':phone});
  static Future<void> entry(int id,String type,int amount,String note) async => (await db).insert('entries',{'customer_id':id,'type':type,'amount':amount,'note':note,'created_at':DateTime.now().toIso8601String()});
  static Future<List<Map<String,Object?>>> history(int id) async => (await db).query('entries',where:'customer_id=?',whereArgs:[id],orderBy:'created_at DESC');
  static Future<Map<String,int>> totals() async {
    final d=await db;
    final r=(await d.rawQuery("SELECT COALESCE(SUM(CASE WHEN type='debt' THEN amount ELSE 0 END),0) debts,COALESCE(SUM(CASE WHEN type='payment' THEN amount ELSE 0 END),0) payments FROM entries")).first;
    final c=(await d.rawQuery('SELECT COUNT(*) n FROM customers')).first;
    return {'debts':(r['debts'] as num).toInt(),'payments':(r['payments'] as num).toInt(),'customers':(c['n'] as num).toInt()};
  }
}

class App extends StatelessWidget {
 const App({super.key});
 @override Widget build(BuildContext context)=>MaterialApp(title:'ديون البقالة',debugShowCheckedModeBanner:false,locale:const Locale('ar'),supportedLocales:const [Locale('ar')],localizationsDelegates:GlobalMaterialLocalizations.delegates,theme:ThemeData(useMaterial3:true,colorScheme:ColorScheme.fromSeed(seedColor:green),scaffoldBackgroundColor:const Color(0xFFFFF9E9)),home:const Home());
}
class Home extends StatefulWidget {const Home({super.key});@override State<Home> createState()=>_HomeState();}
class _HomeState extends State<Home>{
 int tab=0; List<Map<String,Object?>> people=[]; Map<String,int> sums={}; final search=TextEditingController(); final speech=stt.SpeechToText(); bool listening=false; String recent='لا توجد عمليات بعد';
 @override void initState(){super.initState();reload();}
 Future<void> reload()async{final a=await Store.customers();final b=await Store.totals();if(mounted)setState((){people=a;sums=b;});}
 String fmt(Object? v)=>((v as num?)??0).toInt().toString();
 Future<void> voice()async{
  if(!await speech.initialize()){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('التعرف الصوتي غير متاح')));return;}
  setState(()=>listening=true);
  await speech.listen(localeId:'ar',listenFor:const Duration(seconds:12),onResult:(r){if(r.finalResult){speech.stop();setState(()=>listening=false);confirmVoice(r.recognizedWords);}});
 }
 void confirmVoice(String words){
  final match=RegExp(r'(.+?)\s+([0-9٠-٩,،]+)').firstMatch(words);
  if(match==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('لم أتعرف على الاسم والمبلغ. جرّب: أحمد 2500')));return;}
  final n=match.group(1)!.trim();final raw=match.group(2)!.replaceAll(RegExp(r'[^0-9٠-٩]'),'').replaceAllMapped(RegExp(r'[٠-٩]'),(m)=>'٠١٢٣٤٥٦٧٨٩'.indexOf(m.group(0)!).toString());final amount=int.tryParse(raw)??0;
  final name=TextEditingController(text:n),value=TextEditingController(text:amount.toString());
  showDialog(context:context,builder:(ctx)=>AlertDialog(title:const Text('تأكيد الدين قبل الحفظ'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:name,decoration:const InputDecoration(labelText:'اسم العميل')),TextField(controller:value,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'المبلغ بالريال'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{final v=int.tryParse(value.text)??0;final nm=name.text.trim();if(v<=0||nm.isEmpty)return;final found=people.where((x)=>x['name']==nm).toList();int id;if(found.isNotEmpty){id=found.first['id'] as int;}else{await Store.customer(nm,'');final updated=await Store.customers();id=updated.firstWhere((x)=>x['name']==nm)['id'] as int;}await Store.entry(id,'debt',v,'صوت: '+words);if(ctx.mounted)Navigator.pop(ctx);setState(()=>recent='تم تسجيل '+v.toString()+' ريال للعميل '+nm);await reload();},child:const Text('تأكيد وحفظ'))]));
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('ديون البقالة'),actions:[IconButton(onPressed:reload,icon:const Icon(Icons.refresh))]),body:tab==0?home():tab==1?customerList():tab==2?summary():reports(),bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),destinations:const [NavigationDestination(icon:Icon(Icons.mic),label:'الرئيسية'),NavigationDestination(icon:Icon(Icons.people),label:'العملاء'),NavigationDestination(icon:Icon(Icons.account_balance_wallet),label:'الإجمالي'),NavigationDestination(icon:Icon(Icons.receipt),label:'التقارير')]));
 Widget cards()=>GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,childAspectRatio:1.8,children:[metric('إجمالي الديون',sums['debts']),metric('إجمالي السداد',sums['payments']),metric('الصافي',(sums['debts']??0)-(sums['payments']??0)),metric('العملاء',sums['customers'],unit:'')]);
 Widget metric(String title,int? value,{String unit=' ر.ي'})=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[Text(title),Text(fmt(value)+unit,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:19,color:green))])));
 Widget home()=>RefreshIndicator(onRefresh:reload,child:ListView(padding:const EdgeInsets.all(16),children:[cards(),const SizedBox(height:22),Center(child:Text(listening?'جاري الاستماع...':'سجّل الدين بصوتك',style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold))),const SizedBox(height:14),Center(child:InkWell(onTap:voice,child:CircleAvatar(radius:78,backgroundColor:listening?Colors.red:green,child:Icon(listening?Icons.graphic_eq:Icons.mic,size:68,color:Colors.white)))),const SizedBox(height:12),const Center(child:Text('مثال: أحمد علي 2500 ريال')),Card(child:ListTile(leading:const Icon(Icons.history),title:const Text('آخر عملية'),subtitle:Text(recent))),FilledButton.icon(onPressed:addCustomer,icon:const Icon(Icons.person_add),label:const Text('إضافة عميل جديد')),const SizedBox(height:12),...people.take(5).map(personTile)]));
 Widget customerList()=>Column(children:[Padding(padding:const EdgeInsets.all(12),child:TextField(controller:search,onChanged:(_)=>setState((){}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'ابحث عن عميل',border:OutlineInputBorder()))),Expanded(child:ListView(children:people.where((x)=>(x['name'] as String).contains(search.text)).map(personTile).toList()))]);
 Widget personTile(Map<String,Object?> c)=>Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.person)),title:Text(c['name'] as String),subtitle:Text(fmt(c['operations'])+' حركة'),trailing:Text(fmt(c['balance'])+' ر.ي',style:const TextStyle(color:green,fontWeight:FontWeight.bold)),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>PersonPage(person:c))).then((_)=>reload())));
 Widget summary()=>ListView(padding:const EdgeInsets.all(16),children:[cards(),Text('عدد العملاء: '+fmt(sums['customers']))]);
 Widget reports()=>Center(child:FilledButton.icon(onPressed:export,icon:const Icon(Icons.share),label:const Text('مشاركة تقرير CSV')));
 Future<void> export()async{final rows=await (await Store.db).rawQuery('SELECT c.name,e.type,e.amount,e.note,e.created_at FROM entries e JOIN customers c ON c.id=e.customer_id');final data=const ListToCsvConverter().convert([['العميل','النوع','المبلغ','ملاحظة','التاريخ'],...rows.map((r)=>[r['name'],r['type'],r['amount'],r['note'],r['created_at']])]);await Share.share(data,subject:'تقرير ديون البقالة');}
 Future<void> addCustomer()async{final n=TextEditingController(),ph=TextEditingController();await showDialog(context:context,builder:(ctx)=>AlertDialog(title:const Text('إضافة عميل'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:n,decoration:const InputDecoration(labelText:'اسم العميل')),TextField(controller:ph,decoration:const InputDecoration(labelText:'الهاتف اختياري'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{if(n.text.trim().isEmpty)return;await Store.customer(n.text.trim(),ph.text.trim());if(ctx.mounted)Navigator.pop(ctx);await reload();},child:const Text('حفظ'))]));}
}
class PersonPage extends StatefulWidget{const PersonPage({super.key,required this.person});final Map<String,Object?> person;@override State<PersonPage> createState()=>_PersonPageState();}
class _PersonPageState extends State<PersonPage>{List<Map<String,Object?>> rows=[];int balance=0;@override void initState(){super.initState();load();}Future<void> load()async{final x=await Store.history(widget.person['id'] as int);final b=x.fold<int>(0,(s,r)=>s+(r['type']=='debt'?1:-1)*(r['amount'] as int));if(mounted)setState((){rows=x;balance=b;});}
 Future<void> add(String type)async{final a=TextEditingController(),n=TextEditingController();await showDialog(context:context,builder:(ctx)=>AlertDialog(title:Text(type=='debt'?'إضافة دين':'تسجيل سداد'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:a,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'المبلغ')),TextField(controller:n,decoration:const InputDecoration(labelText:'ملاحظة'))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:()async{final v=int.tryParse(a.text)??0;if(v<=0)return;await Store.entry(widget.person['id'] as int,type,v,n.text);if(ctx.mounted)Navigator.pop(ctx);await load();},child:const Text('حفظ'))]));}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.person['name'] as String)),body:ListView(padding:const EdgeInsets.all(16),children:[Card(child:ListTile(title:const Text('الرصيد الحالي'),subtitle:Text(balance.toString()+' ريال يمني',style:const TextStyle(fontSize:24,color:green,fontWeight:FontWeight.bold)))),Row(children:[Expanded(child:FilledButton(onPressed:()=>add('debt'),child:const Text('إضافة دين'))),const SizedBox(width:8),Expanded(child:OutlinedButton(onPressed:()=>add('payment'),child:const Text('تسجيل سداد')))]),const SizedBox(height:12),...rows.map((r)=>Card(child:ListTile(title:Text((r['type']=='debt'?'دين ':'سداد ')+r['amount'].toString()),subtitle:Text((r['note']??'').toString()+'\n'+r['created_at'].toString()))))]));}
