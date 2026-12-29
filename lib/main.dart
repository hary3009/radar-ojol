import 'package:flutter/material.dart';

void main() => runApp(const RadarOjolApp());

class RadarOjolApp extends StatelessWidget {
  const RadarOjolApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'RadarOjol',
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF2F2F7),
        colorSchemeSeed: const Color(0xFF7C3AED),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class Order {
  final String layanan;
  final int argo;
  final String tempat;
  final DateTime jam;
  Order(this.layanan, this.argo, this.tempat, this.jam);
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final layananList = [
    'GrabBike Hemat',
    'GrabBike Standar',
    'GrabFood',
    'GrabMart',
    'GrabExpress',
  ];
  String layanan = 'GrabFood';
  DateTime? jamPickup;
  final argoCtrl = TextEditingController();
  final tempatCtrl = TextEditingController();
  final List<Order> orders = [];

  int get total => orders.fold(0, (a, b) => a + b.argo);

  String rupiah(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
      buf.write(s[i]);
    }
    return 'Rp$buf';
  }

  void simpan() {
    final argo = int.tryParse(argoCtrl.text.replaceAll('.', '')) ?? 0;
    if (argo <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Isi argonya dulu bro')),
      );
      return;
    }
    setState(() {
      orders.insert(0, Order(layanan, argo, tempatCtrl.text.trim(), DateTime.now()));
      jamPickup = null;
      argoCtrl.clear();
      tempatCtrl.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Orderan kesimpan bro')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('RadarOjol',
                style: TextStyle(fontSize: 34, fontWeight: FontWeight.bold)),
            const Text('Catat orderan, baca titik rame',
                style: TextStyle(color: Colors.grey)),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Hari ini', style: TextStyle(color: Colors.grey)),
                    Text(rupiah(total),
                        style: const TextStyle(
                            fontSize: 28, fontWeight: FontWeight.bold)),
                  ]),
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    const Text('Orderan', style: TextStyle(color: Colors.grey)),
                    Text('${orders.length}',
                        style: const TextStyle(
                            fontSize: 28, fontWeight: FontWeight.bold)),
                  ]),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: FilledButton(
                  onPressed: () => setState(() => jamPickup = DateTime.now()),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999)),
                  ),
                  child: Text(
                      jamPickup == null ? 'PICKUP' : 'PICKUP ✓ ${jamPickup!.hour.toString().padLeft(2, '0')}:${jamPickup!.minute.toString().padLeft(2, '0')}',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: simpan,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999)),
                  ),
                  child: const Text('DROPOFF + SIMPAN',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ),
            ]),
            const SizedBox(height: 20),
            const Text('Layanan',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: layananList.map((l) {
                final aktif = l == layanan;
                return ChoiceChip(
                  label: Text(l),
                  selected: aktif,
                  onSelected: (_) => setState(() => layanan = l),
                );
              }).toList(),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: tempatCtrl,
              decoration: InputDecoration(
                labelText: 'Nama toko / resto (boleh rename)',
                hintText: 'Contoh: Geprek Madura deket danau',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: argoCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Argo diterima',
                hintText: 'Contoh: 10200',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 24),
            const Text('Riwayat hari ini',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            if (orders.isEmpty)
              const Text('Belum ada orderan kecatat bro',
                  style: TextStyle(color: Colors.grey)),
            ...orders.map((o) => Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(o.layanan,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                            Text(o.tempat.isEmpty ? '-' : o.tempat,
                                style: const TextStyle(color: Colors.grey)),
                          ]),
                      Text(rupiah(o.argo),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }
}
