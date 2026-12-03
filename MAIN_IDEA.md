I want to build a personal expense tracker for myself which will tell me all of my analytics and all. It should be a mobile app and it should be connected to my gpay/upi account and it should fetch all of my transactions and it should categorise them and it should show me the analytics and all. If there no api for gpay/upi thenit can fetch the notifications which come after the payments and extract all the details from it like transaction id, amount, merchant name, date, time etc.

I want to build this for myself, for personal use, and also it should be able to read through UPI messages/normal messages(like eg: Your a/c XXXXX52 debited for payee 865xxxxx!ptyes for Rs. 100.00 on 2026-05-28, ref 651xxxxxxx.If not you, report to your bank immediately-IOB.) so that it can automatically update my bank balance and all and also give me insights

Features:
- Automatically categorize transactions.
- Detect unusual spending.
- Forecast monthly expenses.
- Identify recurring subscriptions.
- Generate personalized spending insights.
- Explain changes in spending patterns.

AI/ML concepts:
- Classification.
- Time-series forecasting.
- Clustering.
- Anomaly detection.
- NLP.
,etc.

Tech stack: Python(ai service), Node.js(for backend + common backend) XGBoost(or suggest better if u any other have), Scikit-learn(or suggest better if u have any), FastAPI, React/next.js,Flutter/dart for android (it will be mostly a mobile app), MongoDB.

Unique addition: Generate explainable financial insights using an LLM grounded in the user's actual transaction history.

Connect to this repo. https://github.com/rb-369/Smart-Track-AI.git.

All of my data should be private, like the payment info and all. And not accessable by anyone else only by actual users and proper history should be stored

It should be scalable into multiple users in the future.

Also 1st if the msg is detetcted then it(Payment ) should be noted/added to the db automatically, then later user can add context to it.

The workflow is that the user makes the payment, then our app/AI sees/detects the notifications on our mobile. After that it stores it in the database and after that the user can add context to it. Then analytics and all is performed. 

also connect to this repo: https://github.com/rb-369/Smart-Track-AI.git