import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/ledger.dart';

final _money = NumberFormat.currency(locale: 'pt_BR', symbol: r'R$');

/// Centavos -> "R$ 1.234,56".
String money(int cents) => _money.format(cents / 100);

String _capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// "Qua, 18 de nov."
String dayTitle(DateTime d) => _capitalize(DateFormat("EEE, d 'de' MMM", 'pt_BR').format(d));

/// "Novembro 2026"
String monthTitle(DateTime d) => _capitalize(DateFormat('MMMM yyyy', 'pt_BR').format(d));

/// "18/11"
String shortDate(DateTime d) => DateFormat('dd/MM', 'pt_BR').format(d);

/// Etiqueta de uma previsão: "Previsão", "Previsão · resta R$ 30,00 de R$ 100,00", "Previsão expirada"...
String forecastLabel(ForecastInfo f) => switch (f.state) {
  ForecastState.open => f.abated > 0 ? 'Previsão · resta ${money(f.remaining)} de ${money(f.planned)}' : 'Previsão',
  ForecastState.closed => 'Previsão encerrada',
  ForecastState.expired => 'Previsão expirada',
};

/// Formato da API: AAAA-MM-DD.
String apiDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

Color? hexColor(String? hex) {
  if (hex == null || !hex.startsWith('#') || hex.length != 7) return null;
  final v = int.tryParse(hex.substring(1), radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

/// Cor -> "#RRGGBB".
String colorHex(Color c) {
  final v = c.toARGB32() & 0xFFFFFF;
  return '#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// Um ícone que dá para escolher nas categorias: nome salvo na API, ícone e nome em português
/// (para a busca).
class CategoryIconDef {
  const CategoryIconDef(this.name, this.icon, this.label);
  final String name;
  final IconData icon;
  final String label;
}

/// Ícones das categorias, por grupo (na ordem de exibição). Os nomes são o que fica salvo na
/// API: não mude os que já existem.
const categoryIconGroups = <(String, List<CategoryIconDef>)>[
  (
    'Dinheiro e trabalho',
    [
      CategoryIconDef('payments', Icons.payments_outlined, 'pagamentos dinheiro'),
      CategoryIconDef('work', Icons.work_outline, 'trabalho salário'),
      CategoryIconDef('business_center', Icons.business_center_outlined, 'negócio empresa'),
      CategoryIconDef('trending_up', Icons.trending_up, 'investimentos rendimento'),
      CategoryIconDef('show_chart', Icons.show_chart, 'ações bolsa gráfico'),
      CategoryIconDef('pie_chart', Icons.pie_chart_outline, 'carteira divisão'),
      CategoryIconDef('savings', Icons.savings_outlined, 'poupança cofrinho reserva'),
      CategoryIconDef('account_balance', Icons.account_balance_outlined, 'banco'),
      CategoryIconDef('account_balance_wallet', Icons.account_balance_wallet_outlined, 'carteira'),
      CategoryIconDef('attach_money', Icons.attach_money, 'dinheiro cifrão'),
      CategoryIconDef('paid', Icons.paid_outlined, 'pago moeda'),
      CategoryIconDef('local_atm', Icons.local_atm_outlined, 'saque caixa eletrônico'),
      CategoryIconDef('currency_exchange', Icons.currency_exchange, 'câmbio troca moeda'),
      CategoryIconDef('credit_card', Icons.credit_card, 'cartão crédito'),
      CategoryIconDef('point_of_sale', Icons.point_of_sale, 'vendas maquininha'),
      CategoryIconDef('request_quote', Icons.request_quote_outlined, 'orçamento cotação'),
      CategoryIconDef('percent', Icons.percent, 'juros taxa imposto'),
      CategoryIconDef('handshake', Icons.handshake_outlined, 'acordo empréstimo freela'),
      CategoryIconDef('add_circle', Icons.add_circle_outline, 'outras receitas extra'),
      CategoryIconDef('redeem', Icons.redeem, 'resgate prêmio cashback'),
      CategoryIconDef('volunteer_activism', Icons.volunteer_activism_outlined, 'doação caridade dízimo'),
    ],
  ),
  (
    'Casa',
    [
      CategoryIconDef('home', Icons.home_outlined, 'casa aluguel moradia'),
      CategoryIconDef('apartment', Icons.apartment, 'apartamento condomínio prédio'),
      CategoryIconDef('key', Icons.key, 'chave imóvel'),
      CategoryIconDef('bolt', Icons.bolt, 'luz energia'),
      CategoryIconDef('water_drop', Icons.water_drop_outlined, 'água'),
      CategoryIconDef('local_fire_department', Icons.local_fire_department_outlined, 'gás fogo'),
      CategoryIconDef('wifi', Icons.wifi, 'internet wifi'),
      CategoryIconDef('router', Icons.router_outlined, 'roteador internet'),
      CategoryIconDef('tv', Icons.tv, 'tv televisão streaming'),
      CategoryIconDef('lightbulb', Icons.lightbulb_outline, 'lâmpada ideia'),
      CategoryIconDef('chair', Icons.chair_outlined, 'móveis cadeira sofá'),
      CategoryIconDef('bed', Icons.bed_outlined, 'cama quarto'),
      CategoryIconDef('kitchen', Icons.kitchen_outlined, 'cozinha geladeira'),
      CategoryIconDef('cleaning_services', Icons.cleaning_services_outlined, 'limpeza faxina diarista'),
      CategoryIconDef('local_laundry_service', Icons.local_laundry_service_outlined, 'lavanderia roupa'),
      CategoryIconDef('yard', Icons.yard_outlined, 'jardim plantas'),
      CategoryIconDef('build', Icons.build_outlined, 'manutenção conserto'),
      CategoryIconDef('handyman', Icons.handyman_outlined, 'reforma ferramentas'),
      CategoryIconDef('security', Icons.security, 'segurança alarme'),
    ],
  ),
  (
    'Comida',
    [
      CategoryIconDef('restaurant', Icons.restaurant, 'restaurante alimentação'),
      CategoryIconDef('shopping_cart', Icons.shopping_cart_outlined, 'mercado supermercado'),
      CategoryIconDef('local_grocery_store', Icons.local_grocery_store_outlined, 'feira hortifruti'),
      CategoryIconDef('local_cafe', Icons.local_cafe_outlined, 'café padaria'),
      CategoryIconDef('bakery_dining', Icons.bakery_dining_outlined, 'padaria pão'),
      CategoryIconDef('fastfood', Icons.fastfood_outlined, 'lanche fast food'),
      CategoryIconDef('lunch_dining', Icons.lunch_dining_outlined, 'hambúrguer almoço'),
      CategoryIconDef('local_pizza', Icons.local_pizza_outlined, 'pizza'),
      CategoryIconDef('ramen_dining', Icons.ramen_dining_outlined, 'japonês oriental'),
      CategoryIconDef('set_meal', Icons.set_meal_outlined, 'peixe refeição'),
      CategoryIconDef('egg', Icons.egg_outlined, 'ovos café da manhã'),
      CategoryIconDef('icecream', Icons.icecream_outlined, 'sorvete doce'),
      CategoryIconDef('delivery_dining', Icons.delivery_dining_outlined, 'delivery ifood entrega'),
      CategoryIconDef('local_bar', Icons.local_bar_outlined, 'bar drinks'),
      CategoryIconDef('wine_bar', Icons.wine_bar_outlined, 'vinho'),
      CategoryIconDef('liquor', Icons.liquor_outlined, 'bebidas'),
    ],
  ),
  (
    'Transporte',
    [
      CategoryIconDef('directions_car', Icons.directions_car_outlined, 'carro'),
      CategoryIconDef('local_gas_station', Icons.local_gas_station_outlined, 'combustível gasolina posto'),
      CategoryIconDef('ev_station', Icons.ev_station_outlined, 'recarga elétrico'),
      CategoryIconDef('car_repair', Icons.car_repair, 'mecânico oficina revisão'),
      CategoryIconDef('local_parking', Icons.local_parking, 'estacionamento'),
      CategoryIconDef('toll', Icons.toll_outlined, 'pedágio'),
      CategoryIconDef('local_taxi', Icons.local_taxi_outlined, 'táxi uber 99'),
      CategoryIconDef('two_wheeler', Icons.two_wheeler, 'moto'),
      CategoryIconDef('pedal_bike', Icons.pedal_bike, 'bicicleta'),
      CategoryIconDef('directions_bus', Icons.directions_bus_outlined, 'ônibus'),
      CategoryIconDef('subway', Icons.subway_outlined, 'metrô'),
      CategoryIconDef('train', Icons.train_outlined, 'trem'),
      CategoryIconDef('flight', Icons.flight_outlined, 'avião passagem viagem'),
      CategoryIconDef('directions_boat', Icons.directions_boat_outlined, 'barco'),
      CategoryIconDef('local_shipping', Icons.local_shipping_outlined, 'frete mudança caminhão'),
    ],
  ),
  (
    'Saúde e bem-estar',
    [
      CategoryIconDef('favorite', Icons.favorite_outline, 'saúde coração'),
      CategoryIconDef('medical_services', Icons.medical_services_outlined, 'médico consulta plano'),
      CategoryIconDef('local_hospital', Icons.local_hospital_outlined, 'hospital'),
      CategoryIconDef('medication', Icons.medication_outlined, 'remédio farmácia'),
      CategoryIconDef('vaccines', Icons.vaccines_outlined, 'vacina exame'),
      CategoryIconDef('monitor_heart', Icons.monitor_heart_outlined, 'exames check-up'),
      CategoryIconDef('healing', Icons.healing, 'curativo tratamento'),
      CategoryIconDef('psychology', Icons.psychology_outlined, 'terapia psicólogo'),
      CategoryIconDef('visibility', Icons.visibility_outlined, 'óculos oftalmologista'),
      CategoryIconDef('spa', Icons.spa_outlined, 'spa massagem'),
      CategoryIconDef('self_improvement', Icons.self_improvement, 'yoga meditação'),
      CategoryIconDef('face', Icons.face_outlined, 'beleza estética'),
      CategoryIconDef('content_cut', Icons.content_cut, 'cabelo barbeiro salão'),
      CategoryIconDef('fitness_center', Icons.fitness_center_outlined, 'academia'),
      CategoryIconDef('directions_run', Icons.directions_run, 'corrida esporte'),
      CategoryIconDef('sports_soccer', Icons.sports_soccer, 'futebol'),
      CategoryIconDef('sports_tennis', Icons.sports_tennis, 'tênis'),
      CategoryIconDef('pool', Icons.pool, 'natação piscina'),
      CategoryIconDef('hiking', Icons.hiking, 'trilha caminhada'),
    ],
  ),
  (
    'Família, educação e pets',
    [
      CategoryIconDef('family_restroom', Icons.family_restroom, 'família'),
      CategoryIconDef('child_care', Icons.child_care_outlined, 'filhos bebê'),
      CategoryIconDef('baby_changing_station', Icons.baby_changing_station_outlined, 'fraldas bebê'),
      CategoryIconDef('toys', Icons.toys_outlined, 'brinquedos'),
      CategoryIconDef('elderly', Icons.elderly, 'idosos pais'),
      CategoryIconDef('cake', Icons.cake_outlined, 'aniversário festa'),
      CategoryIconDef('pets', Icons.pets_outlined, 'pet cachorro gato veterinário'),
      CategoryIconDef('school', Icons.school_outlined, 'escola faculdade educação'),
      CategoryIconDef('backpack', Icons.backpack_outlined, 'material escolar mochila'),
      CategoryIconDef('menu_book', Icons.menu_book_outlined, 'livros'),
      CategoryIconDef('auto_stories', Icons.auto_stories_outlined, 'leitura curso'),
      CategoryIconDef('science', Icons.science_outlined, 'ciência laboratório'),
    ],
  ),
  (
    'Lazer',
    [
      CategoryIconDef('celebration', Icons.celebration_outlined, 'festa comemoração'),
      CategoryIconDef('festival', Icons.festival_outlined, 'evento show'),
      CategoryIconDef('confirmation_number', Icons.confirmation_number_outlined, 'ingresso'),
      CategoryIconDef('movie', Icons.movie_outlined, 'cinema filme'),
      CategoryIconDef('theater_comedy', Icons.theater_comedy_outlined, 'teatro'),
      CategoryIconDef('music_note', Icons.music_note_outlined, 'música'),
      CategoryIconDef('headphones', Icons.headphones_outlined, 'fone podcast'),
      CategoryIconDef('sports_esports', Icons.sports_esports_outlined, 'games jogos'),
      CategoryIconDef('casino', Icons.casino_outlined, 'jogo aposta'),
      CategoryIconDef('camera_alt', Icons.camera_alt_outlined, 'foto câmera'),
      CategoryIconDef('palette', Icons.palette_outlined, 'arte hobby'),
      CategoryIconDef('park', Icons.park_outlined, 'parque passeio'),
      CategoryIconDef('beach_access', Icons.beach_access_outlined, 'praia férias'),
      CategoryIconDef('luggage', Icons.luggage_outlined, 'viagem mala'),
      CategoryIconDef('hotel', Icons.hotel_outlined, 'hotel hospedagem'),
      CategoryIconDef('attractions', Icons.attractions_outlined, 'diversão parque'),
    ],
  ),
  (
    'Compras',
    [
      CategoryIconDef('shopping_bag', Icons.shopping_bag_outlined, 'compras'),
      CategoryIconDef('local_mall', Icons.local_mall_outlined, 'shopping'),
      CategoryIconDef('storefront', Icons.storefront_outlined, 'loja'),
      CategoryIconDef('checkroom', Icons.checkroom_outlined, 'roupas vestuário'),
      CategoryIconDef('dry_cleaning', Icons.dry_cleaning_outlined, 'lavanderia terno'),
      CategoryIconDef('diamond', Icons.diamond_outlined, 'joias'),
      CategoryIconDef('watch', Icons.watch_outlined, 'relógio acessórios'),
      CategoryIconDef('card_giftcard', Icons.card_giftcard_outlined, 'presente'),
      CategoryIconDef('local_florist', Icons.local_florist_outlined, 'flores'),
      CategoryIconDef('phone_iphone', Icons.phone_iphone_outlined, 'celular'),
      CategoryIconDef('computer', Icons.computer, 'computador notebook'),
      CategoryIconDef('devices', Icons.devices_outlined, 'eletrônicos'),
      CategoryIconDef('inventory', Icons.inventory_2_outlined, 'encomenda pacote'),
      CategoryIconDef('sell', Icons.sell_outlined, 'promoção etiqueta'),
    ],
  ),
  (
    'Contas e serviços',
    [
      CategoryIconDef('receipt_long', Icons.receipt_long_outlined, 'contas boleto'),
      CategoryIconDef('description', Icons.description_outlined, 'documentos cartório'),
      CategoryIconDef('subscriptions', Icons.subscriptions_outlined, 'assinaturas streaming'),
      CategoryIconDef('cloud', Icons.cloud_outlined, 'nuvem armazenamento'),
      CategoryIconDef('phone', Icons.phone_outlined, 'telefone plano'),
      CategoryIconDef('shield', Icons.shield_outlined, 'seguro'),
      CategoryIconDef('gavel', Icons.gavel, 'impostos jurídico advogado'),
      CategoryIconDef('local_post_office', Icons.local_post_office_outlined, 'correios'),
      CategoryIconDef('print', Icons.print_outlined, 'impressão gráfica'),
      CategoryIconDef('engineering', Icons.engineering_outlined, 'serviços técnico'),
      CategoryIconDef('design_services', Icons.design_services_outlined, 'design freela'),
      CategoryIconDef('church', Icons.church_outlined, 'igreja religião'),
      CategoryIconDef('recycling', Icons.recycling, 'reciclagem'),
      CategoryIconDef('public', Icons.public, 'internacional exterior'),
    ],
  ),
  (
    'Outros',
    [
      CategoryIconDef('label', Icons.label_outline, 'etiqueta geral'),
      CategoryIconDef('more_horiz', Icons.more_horiz, 'outros diversos'),
      CategoryIconDef('star', Icons.star_outline, 'estrela favorito'),
      CategoryIconDef('flag', Icons.flag_outlined, 'meta objetivo'),
      CategoryIconDef('emoji_events', Icons.emoji_events_outlined, 'conquista troféu'),
      CategoryIconDef('rocket_launch', Icons.rocket_launch_outlined, 'projeto sonho'),
      CategoryIconDef('bookmark', Icons.bookmark_outline, 'marcador'),
      CategoryIconDef('push_pin', Icons.push_pin_outlined, 'fixado'),
      CategoryIconDef('event', Icons.event_outlined, 'evento data'),
      CategoryIconDef('schedule', Icons.schedule, 'tempo agendado'),
      CategoryIconDef('lock', Icons.lock_outline, 'bloqueado privado'),
      CategoryIconDef('eco', Icons.eco_outlined, 'sustentável natureza'),
      CategoryIconDef('warning', Icons.warning_amber, 'imprevisto emergência'),
      CategoryIconDef('help', Icons.help_outline, 'dúvida'),
    ],
  ),
];

final Map<String, CategoryIconDef> _icons = {
  for (final (_, list) in categoryIconGroups)
    for (final d in list) d.name: d,
};

IconData categoryIcon(String? name) => _icons[name]?.icon ?? Icons.label_outline;

/// Nomes de ícone disponíveis para categorias (na ordem de exibição).
List<String> get categoryIconNames => _icons.keys.toList();
