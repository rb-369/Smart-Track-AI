export default function HomePage() {
  return (
    <main className="mx-auto flex min-h-screen max-w-4xl flex-col items-center justify-center px-6 py-16 text-center">
      <span className="mb-3 rounded-full border border-neutral-800 bg-neutral-900 px-3 py-1 text-xs font-medium text-neutral-300">
        Smart-Track-AI
      </span>
      <h1 className="text-4xl font-semibold tracking-tight text-white sm:text-5xl">
        Privacy-First Expense Intelligence
      </h1>
      <p className="mt-4 max-w-xl text-base text-neutral-400">
        Automated bank SMS ingestion, post-payment context capture, ML-powered
        analytics, and explainable Qdrant RAG insights.
      </p>
    </main>
  );
}
