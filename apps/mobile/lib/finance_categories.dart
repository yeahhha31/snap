const expenseCategories = [
  'groceries',
  'dining',
  'transport',
  'car',
  'housing',
  'health',
  'education',
  'entertainment',
  'clothing',
  'electronics',
  'gifts',
  'travel',
  'otherExpense',
];

const incomeCategories = ['salary', 'freelance', 'business', 'otherIncome'];

List<String> categoriesFor(String kind) => switch (kind) {
  'expense' => expenseCategories,
  'income' => incomeCategories,
  _ => const [],
};
